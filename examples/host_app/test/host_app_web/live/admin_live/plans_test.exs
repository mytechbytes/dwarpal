defmodule HostAppWeb.AdminLive.PlansTest do
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.{Plans, TestHelpers}

  setup %{conn: conn} do
    {:ok, admin} =
      Dwarpal.Platform.grant(TestHelpers.confirmed_user_fixture(), "platform_admin")

    owner = TestHelpers.confirmed_user_fixture()
    workspace = TestHelpers.workspace_fixture(owner, %{slug: "plan-host"})
    %{conn: conn, admin: admin, owner: owner, workspace: workspace}
  end

  test "an operator ends, extends and activates a plan", %{conn: conn, admin: admin} = ctx do
    id = ctx.workspace.id
    {:ok, lv, _} = conn |> log_in_user(admin) |> live(~p"/admin/workspaces?q=plan-host")

    lv |> element("#expire_#{id}") |> render_click()
    assert has_element?(lv, "#plan_#{id}", "Plan ended")

    lv |> element("#extend_#{id}") |> render_click()
    assert has_element?(lv, "#plan_#{id}", "14 days left")

    lv |> element("#activate_#{id}") |> render_click()
    refute has_element?(lv, "#plan_#{id}")
    assert Plans.status(ctx.workspace).status == :active
  end

  test "members see the trial and read-only banners", %{conn: conn} = ctx do
    conn = log_in_user(conn, ctx.owner)

    {:ok, lv, _} = live(conn, ~p"/w/plan-host")
    refute has_element?(lv, "#plan_banner")

    Plans.start_trial(ctx.workspace, DateTime.add(DateTime.utc_now(), 5 * 86_400 - 60))
    {:ok, lv, _} = live(conn, ~p"/w/plan-host")
    assert has_element?(lv, "#plan_banner", "5 days left")

    Plans.expire(ctx.workspace)
    {:ok, lv, _} = live(conn, ~p"/w/plan-host")
    assert has_element?(lv, "#plan_banner", "read-only")
  end
end
