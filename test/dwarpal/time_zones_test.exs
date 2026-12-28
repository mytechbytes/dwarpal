defmodule Dwarpal.TimeZonesTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, TimeZones, Workspaces}

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "zones", time_zone: "Asia/Tokyo"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  test "a new account follows the workspace", %{owner: owner} do
    assert owner.time_zone == nil
  end

  test "the workspace's zone is used until the person picks one", %{owner: owner, scope: scope} do
    assert TimeZones.for_scope(scope) == "Asia/Tokyo"

    {:ok, owner} = Accounts.update_user_profile(owner, %{time_zone: "Asia/Kolkata"})
    assert TimeZones.for_scope(%{scope | user: owner}) == "Asia/Kolkata"

    {:ok, owner} = Accounts.update_user_profile(owner, %{time_zone: ""})
    assert TimeZones.for_scope(%{scope | user: owner}) == "Asia/Tokyo"
  end

  test "outside a workspace, the one last opened counts", %{owner: owner, workspace: workspace} do
    assert TimeZones.for_scope(Dwarpal.Scope.for_user(owner)) == "Etc/UTC"

    owner = Workspaces.touch_last_used(owner, workspace)
    assert TimeZones.for_scope(Dwarpal.Scope.for_user(owner)) == "Asia/Tokyo"
  end
end
