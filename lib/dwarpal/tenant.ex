defmodule Dwarpal.Tenant do
  @moduledoc """
  Sets the workspace for Postgres row-level security (WS-12).

  Every policy Dwarpal generates compares a row's `workspace_id` with the
  `app.workspace_id` setting. `transaction/2` opens a transaction and sets that
  setting for it with `set_config(..., true)`, which is `SET LOCAL`: it ends
  with the transaction, so a pooled connection never carries it to another
  request.

      Dwarpal.Tenant.transaction(scope, fn ->
        Invoice |> Dwarpal.Query.scoped(scope) |> Repo.all()
      end)

  Inside it, a query that forgets its `workspace_id` filter still sees only
  this workspace's rows, and an insert for another workspace is refused by the
  database.

  The app must connect as a role that does not own the tables and is not a
  superuser, or Postgres skips the policies. See `Dwarpal.Migration`. With
  `rls.enabled`, a warning is logged once if the role is a superuser or has
  `BYPASSRLS`.

  When `rls.enabled` is `false`, no setting is sent and only the transaction
  is opened; the `Dwarpal.Query` filters still apply.

  ## Handling a constraint error inside

  A unique or foreign-key violation aborts a Postgres transaction, even when
  Ecto turns it into a changeset error. To show that error and keep going, ask
  for a savepoint on the insert:

      Tenant.transaction(scope, fn ->
        Repo.insert(changeset, mode: :savepoint)
      end)

  Without it, the changeset error is still returned, but the transaction is
  rolled back, and anything else you did in it is lost.
  """

  alias Dwarpal.Scope

  require Logger

  @workspace_setting "app.workspace_id"
  @system_setting "app.system"

  @doc """
  Runs `fun` in a transaction for the scope's workspace. Takes a
  `Dwarpal.Scope` or a workspace id. Returns what `Repo.transaction/2` returns.

  Raises `Dwarpal.MissingScopeError` when the scope has no workspace.
  """
  @spec transaction(Scope.t() | Ecto.UUID.t(), (-> result), keyword()) ::
          {:ok, result} | {:error, term()}
        when result: term()
  def transaction(scope_or_id, fun, opts \\ [])

  def transaction(%Scope{workspace: %{id: id}}, fun, opts), do: transaction(id, fun, opts)
  def transaction(%Scope{}, _fun, _opts), do: raise(Dwarpal.MissingScopeError)

  def transaction(id, fun, opts) when is_binary(id) and is_function(fun, 0) do
    repo = repo()
    check_role_once(repo)

    repo.transaction(
      fn -> with_setting(repo, @workspace_setting, id, fun) end,
      opts
    )
  end

  @doc """
  Runs `fun` as Dwarpal itself, which may read across workspaces. Only the
  workspace, membership and slug tables allow this; business tables do not.

  Dwarpal uses it to find a user's workspaces before one is chosen. It is
  public so a host app can do the same for its own tenant-resolution code. The
  system setting is put back when `fun` returns, so it does not leak to the
  code that called it. Returns what `fun` returns.
  """
  @spec system((-> result)) :: result when result: term()
  def system(fun) when is_function(fun, 0) do
    if enabled?() do
      repo = repo()
      check_role_once(repo)

      {:ok, result} =
        repo.transaction(fn -> with_setting(repo, @system_setting, "on", fun) end)

      result
    else
      fun.()
    end
  end

  @doc """
  True when row-level security is on in config. It is always off when the app
  has no workspaces (`Dwarpal.Tenancy` `:none`): there are no tenant tables.
  """
  @spec enabled?() :: boolean()
  def enabled?,
    do:
      Dwarpal.Config.get([:rls, :enabled]) and
        Dwarpal.Tenancy.workspaces?(Dwarpal.Tenancy.current())

  # Not at boot: the app's repo starts after Dwarpal does.
  defp check_role_once(repo) do
    if enabled?() and not :persistent_term.get({__MODULE__, :role_checked}, false) do
      :persistent_term.put({__MODULE__, :role_checked}, true)

      query = "SELECT rolsuper OR rolbypassrls FROM pg_roles WHERE rolname = current_user"

      if match?(%{rows: [[true]]}, repo.query!(query)) do
        Logger.warning(
          "Dwarpal: the database role is a superuser or has BYPASSRLS, so row-level " <>
            "security does nothing. Connect as a plain role (see Dwarpal.Migration)."
        )
      end
    end
  end

  # Sets `name` for the rest of the transaction, runs `fun`, then puts the
  # previous value back, so nested calls do not undo each other.
  defp with_setting(repo, name, value, fun) do
    if enabled?() do
      %{rows: [[previous, _]]} =
        repo.query!("SELECT current_setting($1, true), set_config($1, $2, true)", [name, value])

      result = fun.()
      restore(repo, name, previous || "")
      result
    else
      fun.()
    end
  end

  # A constraint error the caller handled (for example a unique index turned
  # into a changeset error) leaves Postgres with an aborted transaction, where
  # no query can run. There is nothing to restore then: the setting goes with
  # the transaction.
  defp restore(repo, name, value) do
    repo.query!("SELECT set_config($1, $2, true)", [name, value])
    :ok
  rescue
    error in Postgrex.Error ->
      case error.postgres do
        %{code: :in_failed_sql_transaction} -> :ok
        _ -> reraise error, __STACKTRACE__
      end
  end

  defp repo, do: Dwarpal.Config.get(:repo)
end
