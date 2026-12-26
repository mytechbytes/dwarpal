defmodule HostAppWeb.AdminLive.FeaturesTest do
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.{Features, TestHelpers}

  setup %{conn: conn} do
    Features.reset()
    on_exit(&Features.reset/0)

    {:ok, admin} =
      Dwarpal.Platform.grant(TestHelpers.confirmed_user_fixture(), "platform_admin")

    owner = TestHelpers.confirmed_user_fixture()
    workspace = TestHelpers.workspace_fixture(owner, %{slug: "flag-host"})
    %{conn: log_in_user(conn, admin), workspace: workspace}
  end

  test "switches a feature for everyone", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/admin/features")

    lv |> form("#global_csv_export") |> render_change(%{"value" => "false"})
    refute Features.enabled?(:csv_export)

    lv |> form("#global_csv_export") |> render_change(%{"value" => "default"})
    assert Features.enabled?(:csv_export)
  end

  test "sets and removes a workspace's own setting", %{conn: conn, workspace: workspace} do
    {:ok, lv, _} = live(conn, ~p"/admin/features")

    lv |> form("#add_csv_export", %{"slug" => "flag-host", "value" => "false"}) |> render_submit()
    refute Features.enabled?(:csv_export, workspace)
    assert has_element?(lv, "#override_csv_export_flag-host")

    lv |> element("#remove_csv_export_flag-host") |> render_click()
    assert Features.enabled?(:csv_export, workspace)

    assert lv |> form("#add_csv_export", %{"slug" => "nowhere"}) |> render_submit() =~
             "No workspace has that address."
  end

  test "is for operators with the permission only", %{conn: conn} do
    user = TestHelpers.confirmed_user_fixture()

    assert_raise Dwarpal.ForbiddenError, fn ->
      conn |> log_in_user(user) |> live(~p"/admin/features")
    end
  end
end
