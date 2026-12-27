defmodule Dwarpal.Admin do
  @moduledoc """
  The platform admin console's backend (AD-02): searching users and workspaces,
  suspending them, and resetting a user's sign-in.

  These are platform operations — the people who run the product, not members of
  any workspace — so they read and write through `Dwarpal.Tenant.system/1` and
  are gated by platform permissions (RP-06), not workspace ones:

    * reading (`search_users/3`, `search_workspaces/3`, `get_user/2`) needs
      `platform_users:read` or `platform_workspaces:read`, which the default
      `support` role holds;
    * acting on a user (`suspend_user/2`, `unsuspend_user/2`, `reset_sign_in/2`)
      needs `platform_users:manage`, which only `platform_admin` holds.

  Suspending or unsuspending a workspace is `Dwarpal.Workspaces.suspend_workspace/2`
  and `unsuspend_workspace/2` (needs `platform_workspaces:suspend`).

  A read raises `Dwarpal.ForbiddenError` without the permission; an action
  returns `{:error, :forbidden}`.
  """

  import Ecto.Query

  alias Dwarpal.{Accounts, ApiTokens, Audit, Scope, Tenant}
  alias Dwarpal.Accounts.User
  alias Dwarpal.Workspaces.Workspace

  defp repo, do: Dwarpal.Config.get(:repo)

  @default_limit 25

  @doc """
  Users whose email or name contains `query` (case-insensitive), newest first.
  An empty query lists the newest users. Needs `platform_users:read`.

  Options: `:limit` (default #{@default_limit}), `:offset` (default 0, for paging)
  and `:status`, a list of `"suspended"` and/or `"locked"`: only users in any
  of those states.
  """
  @spec search_users(Scope.t(), String.t(), keyword()) :: [User.t()]
  def search_users(%Scope{} = scope, query \\ "", opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_users:read")
    limit = Keyword.get(opts, :limit, @default_limit)
    offset = Keyword.get(opts, :offset, 0)

    Tenant.system(fn ->
      query
      |> users_query(opts)
      |> order_by([u], desc: u.inserted_at, desc: u.id)
      |> limit(^limit)
      |> offset(^offset)
      |> repo().all()
    end)
  end

  @doc """
  How many users match `search_users/3` with the same `query` and `:status`
  (paging options are ignored). Needs `platform_users:read`.
  """
  @spec count_users(Scope.t(), String.t(), keyword()) :: non_neg_integer()
  def count_users(%Scope{} = scope, query \\ "", opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_users:read")
    Tenant.system(fn -> query |> users_query(opts) |> repo().aggregate(:count) end)
  end

  defp users_query(query, opts) do
    User
    |> search_where(query, [:email, :name])
    |> user_status(List.wrap(opts[:status]))
  end

  defp user_status(queryable, []), do: queryable

  defp user_status(queryable, statuses) do
    now = DateTime.utc_now()

    condition =
      Enum.reduce(statuses, dynamic(false), fn
        "suspended", acc -> dynamic([u], ^acc or not is_nil(u.suspended_at))
        "locked", acc -> dynamic([u], ^acc or u.locked_until > ^now)
        _other, acc -> acc
      end)

    where(queryable, ^condition)
  end

  @doc """
  Workspaces whose name or slug contains `query`, newest first (soft-deleted
  ones included). An empty query lists the newest. Needs `platform_workspaces:read`.

  Options: `:limit` (default #{@default_limit}), `:offset` (default 0, for paging)
  and `:status`, a list of `"suspended"` and/or `"deleted"`: only workspaces in
  any of those states.
  """
  @spec search_workspaces(Scope.t(), String.t(), keyword()) :: [Workspace.t()]
  def search_workspaces(%Scope{} = scope, query \\ "", opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_workspaces:read")
    limit = Keyword.get(opts, :limit, @default_limit)
    offset = Keyword.get(opts, :offset, 0)

    Tenant.system(fn ->
      query
      |> workspaces_query(opts)
      |> order_by([w], desc: w.inserted_at, desc: w.id)
      |> limit(^limit)
      |> offset(^offset)
      |> repo().all()
    end)
  end

  @doc """
  How many workspaces match `search_workspaces/3` with the same `query` and
  `:status` (paging options are ignored). Needs `platform_workspaces:read`.
  """
  @spec count_workspaces(Scope.t(), String.t(), keyword()) :: non_neg_integer()
  def count_workspaces(%Scope{} = scope, query \\ "", opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_workspaces:read")
    Tenant.system(fn -> query |> workspaces_query(opts) |> repo().aggregate(:count) end)
  end

  defp workspaces_query(query, opts) do
    Workspace
    |> search_where(query, [:name, :slug])
    |> workspace_status(List.wrap(opts[:status]))
  end

  defp workspace_status(queryable, []), do: queryable

  defp workspace_status(queryable, statuses) do
    condition =
      Enum.reduce(statuses, dynamic(false), fn
        "suspended", acc -> dynamic([w], ^acc or w.status == "suspended")
        "deleted", acc -> dynamic([w], ^acc or not is_nil(w.deleted_at))
        _other, acc -> acc
      end)

    where(queryable, ^condition)
  end

  @doc "One user by id, or `nil`. Needs `platform_users:read`."
  @spec get_user(Scope.t(), Ecto.UUID.t()) :: User.t() | nil
  def get_user(%Scope{} = scope, id) do
    Dwarpal.platform_authorize!(scope, "platform_users:read")

    case Ecto.UUID.cast(id) do
      {:ok, id} -> Tenant.system(fn -> repo().get(User, id) end)
      :error -> nil
    end
  end

  @doc """
  Suspends a user (AD-02): blocks sign-in and ends their sessions. Needs
  `platform_users:manage`. Returns `{:ok, user}`, `{:error, :forbidden}` or
  `{:error, :not_found}`.
  """
  @spec suspend_user(Scope.t(), Ecto.UUID.t()) ::
          {:ok, User.t()} | {:error, :forbidden | :not_found}
  def suspend_user(%Scope{} = scope, id) do
    with_user(scope, id, fn user ->
      transact(fn ->
        updated = update_user(user, suspended_at: now())
        tokens = Accounts.delete_all_user_session_tokens(updated)
        ApiTokens.revoke_all_for_user(updated)
        audit(scope, "user.suspended", user)
        {updated, tokens}
      end)
      |> disconnect()
    end)
  end

  @doc "Lifts a user's suspension (AD-02). Needs `platform_users:manage`."
  @spec unsuspend_user(Scope.t(), Ecto.UUID.t()) ::
          {:ok, User.t()} | {:error, :forbidden | :not_found}
  def unsuspend_user(%Scope{} = scope, id) do
    with_user(scope, id, fn user ->
      updated = update_user(user, suspended_at: nil)
      audit(scope, "user.unsuspended", user)
      {:ok, updated}
    end)
  end

  @doc """
  Changes a workspace's plan (AP-08): `{:extend_trial, days}`, `:activate`,
  `{:activate, paid_until}` or `:expire`. Needs
  `platform_workspaces:manage_plans`; audited as `plan.changed`.
  """
  @spec change_plan(Scope.t(), Ecto.UUID.t(), term()) ::
          :ok | {:error, :forbidden | :not_found | :disabled | :too_many_days}
  def change_plan(%Scope{} = scope, workspace_id, change) do
    with {:ok, id} <- Ecto.UUID.cast(workspace_id),
         %Workspace{} <- Tenant.system(fn -> repo().get(Workspace, id) end) do
      Dwarpal.Plans.operator_change(scope, id, change)
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Resets a user's sign-in (AD-02): ends every session, revokes their
  API tokens and clears any failed-attempt lockout, so they can sign in fresh. Needs `platform_users:manage`.
  """
  @spec reset_sign_in(Scope.t(), Ecto.UUID.t()) ::
          {:ok, User.t()} | {:error, :forbidden | :not_found}
  def reset_sign_in(%Scope{} = scope, id) do
    with_user(scope, id, fn user ->
      transact(fn ->
        updated = update_user(user, failed_attempts: 0, locked_until: nil)
        tokens = Accounts.delete_all_user_session_tokens(updated)
        ApiTokens.revoke_all_for_user(updated, personal: true, actor: scope.user)
        audit(scope, "user.sign_in_reset", user)
        {updated, tokens}
      end)
      |> disconnect()
    end)
  end

  ## Internals

  defp with_user(scope, id, fun) do
    with :ok <- ensure(scope, "platform_users:manage"),
         {:ok, id} <- Ecto.UUID.cast(id),
         %User{} = user <- Tenant.system(fn -> repo().get(User, id) end) do
      fun.(user)
    else
      {:error, :forbidden} -> {:error, :forbidden}
      _ -> {:error, :not_found}
    end
  end

  defp ensure(scope, permission) do
    if Dwarpal.platform_can?(scope, permission), do: :ok, else: {:error, :forbidden}
  end

  defp transact(fun), do: Tenant.system(fn -> repo().transaction(fun) end)

  # Open pages close once the sessions are gone for good, not before.
  defp disconnect({:ok, {user, tokens}}) do
    Dwarpal.Auth.disconnect_sessions(tokens)
    {:ok, user}
  end

  defp disconnect(error), do: error

  defp update_user(user, changes) do
    Tenant.system(fn -> user |> Ecto.Changeset.change(changes) |> repo().update!() end)
  end

  defp audit(scope, action, target) do
    Audit.log(action, actor: scope.user, metadata: %{"target_id" => target.id})
  end

  defp search_where(queryable, query, _fields) when query in [nil, ""], do: queryable

  defp search_where(queryable, query, fields) do
    like = "%" <> escape_like(query) <> "%"

    Enum.reduce(fields, queryable, fn field, acc ->
      or_where(acc, [r], ilike(field(r, ^field), ^like))
    end)
  end

  defp escape_like(query) do
    query
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
