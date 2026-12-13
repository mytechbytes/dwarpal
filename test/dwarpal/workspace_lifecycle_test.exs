defmodule Dwarpal.WorkspaceLifecycleTest do
  # async: false — these set the global callbacks config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.TestHelpers
  import Dwarpal.ConfigHelpers

  alias Dwarpal.Workspaces
  alias Dwarpal.Workspaces.Workspace

  defp repo, do: Dwarpal.Config.get(:repo)

  describe "purge_due_workspaces/0 host callback (WS-10)" do
    test "calls delete_workspace_data before removing the workspace" do
      put_config(callbacks: Dwarpal.TestCallbacks)
      workspace = due_workspace()

      assert {1, 0} = Workspaces.purge_due_workspaces()
      assert_received {:delete_workspace_data, id}
      assert id == workspace.id
      assert fetch(workspace) == nil
    end

    test "a callback that returns an error aborts the purge and keeps the workspace" do
      put_config(callbacks: Dwarpal.FailingWorkspaceDeleteCallbacks)
      workspace = due_workspace()

      assert {0, 1} = Workspaces.purge_due_workspaces()
      assert fetch(workspace)
    end

    test "a callback that raises is treated as a failure" do
      put_config(callbacks: Dwarpal.RaisingWorkspaceDeleteCallbacks)
      workspace = due_workspace()

      assert {0, 1} = Workspaces.purge_due_workspaces()
      assert fetch(workspace)
    end
  end

  # A soft-deleted workspace whose retention window has already passed.
  defp due_workspace do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner)
    {:ok, _} = Workspaces.soft_delete_workspace(workspace_scope(owner, workspace))

    at = DateTime.add(DateTime.utc_now(:second), -31 * 86_400, :second)

    Dwarpal.Tenant.system(fn ->
      workspace |> Ecto.Changeset.change(deleted_at: at) |> repo().update!()
    end)

    workspace
  end

  defp fetch(workspace),
    do: Dwarpal.Tenant.system(fn -> repo().get(Workspace, workspace.id) end)
end
