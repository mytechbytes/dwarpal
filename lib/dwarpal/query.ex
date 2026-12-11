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
  """

  import Ecto.Query, only: [where: 3]

  alias Dwarpal.{MissingScopeError, Scope}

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
end
