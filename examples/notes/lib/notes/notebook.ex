defmodule Notes.Notebook do
  @moduledoc """
  With `tenancy: :personal` every user has a workspace of their own. Rows belong
  to the workspace: filter with `Dwarpal.Query.scoped/2` and run inside
  `Dwarpal.Tenant.transaction/2`, so the database enforces it too.
  """
  import Ecto.Query

  alias Dwarpal.{Query, Tenant}
  alias Notes.Notebook.Note
  alias Notes.Repo

  def list_notes(scope) do
    in_workspace(scope, fn ->
      Note |> Query.scoped(scope) |> order_by([n], desc: n.inserted_at) |> Repo.all()
    end)
  end

  def change_note(attrs \\ %{}), do: Note.changeset(%Note{}, attrs)

  def create_note(scope, attrs) do
    workspace_id = Query.workspace_id!(scope)

    in_workspace(scope, fn ->
      %Note{workspace_id: workspace_id} |> Note.changeset(attrs) |> Repo.insert()
    end)
  end

  def delete_note(scope, id) do
    in_workspace(scope, fn ->
      Note |> Query.scoped(scope) |> where([n], n.id == ^id) |> Repo.delete_all()
    end)

    :ok
  end

  defp in_workspace(scope, fun) do
    {:ok, result} = Tenant.transaction(scope, fun)
    result
  end
end
