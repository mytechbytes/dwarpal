defmodule Dwarpal.Query do
  @moduledoc """
  Query helpers that scope tenant data by `workspace_id` (WS-11).

  Every one of them takes a `Dwarpal.Scope` and raises
  `Dwarpal.MissingScopeError` when it has no workspace, so a missing scope is
  caught in dev and test instead of returning everyone's rows.

      import Ecto.Query

      Invoice
      |> Dwarpal.Query.scoped(scope)
      |> where([i], i.status == :open)
      |> Repo.all()

  These filters are the first line of defence and row-level security
  (`Dwarpal.Tenant`) is the second, in case a filter is forgotten.

  ## Data that belongs to a person

  An app that has no workspaces (`Dwarpal.Tenancy` `:none`) keeps its data per
  user. `owned/3` and `put_owner/3` do for `user_id` what `scoped/2` and
  `put_workspace/2` do for `workspace_id`, and raise `Dwarpal.MissingScopeError`
  when nobody is signed in:

      Note
      |> Dwarpal.Query.owned(scope)
      |> Repo.all()

  There is no row-level security behind these. The database does not know who
  the user is, so a forgotten filter shows other people's rows. Test it.
  """

  import Ecto.Query, only: [where: 3]

  alias Dwarpal.{MissingScopeError, Scope}

  @doc "Limits a query to the rows the scope's user owns (`user_id` by default)."
  @spec owned(Ecto.Queryable.t(), Scope.t(), keyword()) :: Ecto.Query.t()
  def owned(queryable, scope, opts \\ [])

  def owned(queryable, %Scope{} = scope, opts) do
    id = user_id!(scope)
    column = Keyword.get(opts, :column, :user_id)
    where(queryable, [q], field(q, ^column) == ^id)
  end

  def owned(_queryable, _other, _opts), do: raise(missing_user())

  @doc """
  The scope's user id. Raises `Dwarpal.MissingScopeError` when nobody is
  signed in.
  """
  @spec user_id!(Scope.t()) :: Ecto.UUID.t()
  def user_id!(%Scope{user: %{id: id}}) when is_binary(id), do: id
  def user_id!(_scope), do: raise(missing_user())

  @doc """
  Puts the scope's user on something about to be inserted: a struct, a
  changeset, or a map of attributes. Any owner already there is replaced, so a
  form cannot choose another user. Option `:column` (default `:user_id`).
  """
  @spec put_owner(struct() | Ecto.Changeset.t() | map(), Scope.t(), keyword()) ::
          struct() | Ecto.Changeset.t() | map()
  def put_owner(target, scope, opts \\ [])

  def put_owner(%Ecto.Changeset{} = changeset, scope, opts),
    do: Ecto.Changeset.force_change(changeset, column(opts), user_id!(scope))

  def put_owner(%_{} = struct, scope, opts),
    do: Map.put(struct, column(opts), user_id!(scope))

  def put_owner(attrs, scope, opts) when is_map(attrs) do
    id = user_id!(scope)
    atom = column(opts)
    string = Atom.to_string(atom)

    if Enum.any?(attrs, fn {key, _} -> is_binary(key) end),
      do: attrs |> Map.delete(atom) |> Map.put(string, id),
      else: attrs |> Map.delete(string) |> Map.put(atom, id)
  end

  defp column(opts), do: Keyword.get(opts, :column, :user_id)

  defp missing_user do
    MissingScopeError.exception(
      message:
        "this needs a scope with a signed-in user; " <>
          "load it with the :require_authenticated hook or the require_authenticated_user plug"
    )
  end

  @doc "Limits a query to the scope's workspace."
  @spec scoped(Ecto.Queryable.t(), Scope.t()) :: Ecto.Query.t()
  def scoped(queryable, %Scope{} = scope) do
    id = workspace_id!(scope)
    where(queryable, [q], q.workspace_id == ^id)
  end

  def scoped(_queryable, _other), do: raise(MissingScopeError)

  @doc "The scope's workspace id. Raises `Dwarpal.MissingScopeError` without one."
  @spec workspace_id!(Scope.t()) :: Ecto.UUID.t()
  def workspace_id!(%Scope{workspace: %{id: id}}) when is_binary(id), do: id
  def workspace_id!(_scope), do: raise(MissingScopeError)

  @doc """
  Puts the scope's workspace on something about to be inserted: a struct, a
  changeset, or a map of attributes. Any `workspace_id` already there is
  replaced, so a form cannot choose another workspace.
  """
  @spec put_workspace(struct() | Ecto.Changeset.t() | map(), Scope.t()) ::
          struct() | Ecto.Changeset.t() | map()
  def put_workspace(%Ecto.Changeset{} = changeset, scope),
    do: Ecto.Changeset.force_change(changeset, :workspace_id, workspace_id!(scope))

  def put_workspace(%_{} = struct, scope),
    do: Map.put(struct, :workspace_id, workspace_id!(scope))

  def put_workspace(attrs, scope) when is_map(attrs) do
    id = workspace_id!(scope)

    # Form params use string keys; mixing the two in one map is an Ecto error.
    if Enum.any?(attrs, fn {key, _} -> is_binary(key) end),
      do: attrs |> Map.delete(:workspace_id) |> Map.put("workspace_id", id),
      else: attrs |> Map.delete("workspace_id") |> Map.put(:workspace_id, id)
  end

  @doc """
  The `order_by` for a sort read from a list's address: `"name"`, or `"-name"`
  for the other way round, when `name` is one of `allowed`. Anything else is
  newest first.
  """
  def order(sort, allowed) do
    {direction, name} =
      case sort do
        "-" <> name -> {:desc, name}
        name -> {:asc, name}
      end

    if name in allowed,
      do: [{direction, String.to_existing_atom(name)}, desc: :id],
      else: [desc: :inserted_at, desc: :id]
  end
end
