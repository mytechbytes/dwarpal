defmodule TeamTasks.Tasks do
  @moduledoc """
  A workspace-owned table with permissions: every function takes the scope,
  checks what the person may do, and filters by the workspace.
  """
  import Ecto.Query

  alias Dwarpal.{Query, Tenant}
  alias TeamTasks.Repo
  alias TeamTasks.Tasks.Task

  def list_tasks(scope) do
    Dwarpal.authorize!(scope, "task:read")

    in_workspace(scope, fn ->
      Task |> Query.scoped(scope) |> order_by([t], [t.done, desc: t.inserted_at]) |> Repo.all()
    end)
  end

  def change_task(attrs \\ %{}), do: Task.changeset(%Task{}, attrs)

  def create_task(scope, attrs) do
    Dwarpal.authorize!(scope, "task:write")
    workspace_id = Query.workspace_id!(scope)

    in_workspace(scope, fn ->
      %Task{workspace_id: workspace_id} |> Task.changeset(attrs) |> Repo.insert()
    end)
  end

  def toggle_task(scope, id) do
    Dwarpal.authorize!(scope, "task:write")

    in_workspace(scope, fn ->
      one(scope, id) |> update([t], set: [done: not t.done]) |> Repo.update_all([])
    end)

    :ok
  end

  def delete_task(scope, id) do
    Dwarpal.authorize!(scope, "task:delete")
    in_workspace(scope, fn -> Repo.delete_all(one(scope, id)) end)
    :ok
  end

  defp one(scope, id), do: Task |> Query.scoped(scope) |> where([t], t.id == ^id)

  defp in_workspace(scope, fun) do
    {:ok, result} = Tenant.transaction(scope, fun)
    result
  end
end
