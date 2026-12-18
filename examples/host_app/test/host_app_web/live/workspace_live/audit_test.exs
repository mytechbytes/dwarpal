defmodule HostAppWeb.WorkspaceLive.AuditTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias Dwarpal.Audit

  setup %{conn: conn} do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "audit-host", name: "Audit Host"})
    %{conn: log_in_user(conn, owner), owner: owner, workspace: workspace}
  end

  test "lists events and filters by action", %{conn: conn, workspace: workspace, owner: owner} do
    Audit.log("alpha.event", workspace: workspace, actor: owner)
    Audit.log("beta.event", workspace: workspace, actor: owner)

    {:ok, lv, _html} = live(conn, ~p"/w/audit-host/audit")

    assert has_element?(lv, "#audit_events")
    assert render(lv) =~ "alpha.event"
    assert render(lv) =~ "beta.event"
    assert render(lv) =~ owner.email

    lv |> form("#audit_filter_form", %{"action" => "alpha.event"}) |> render_change()
    assert render(lv) =~ "alpha.event"
    refute render(lv) =~ "beta.event"
  end

  test "the CSV export link carries the current filters", %{
    conn: conn,
    workspace: workspace,
    owner: owner
  } do
    Audit.log("alpha.event", workspace: workspace, actor: owner)

    {:ok, lv, _html} = live(conn, ~p"/w/audit-host/audit")
    lv |> form("#audit_filter_form", %{"action" => "alpha.event"}) |> render_change()

    assert lv |> element("#audit_export_link") |> render() =~ "action=alpha.event"
  end

  test "downloads the log as CSV", %{conn: conn, workspace: workspace, owner: owner} do
    Audit.log("download.me", workspace: workspace, actor: owner)

    conn = get(conn, ~p"/w/audit-host/audit/export.csv")

    assert response_content_type(conn, :csv)
    body = response(conn, 200)
    assert body =~ "Time,Action,Actor,IP,Metadata"
    assert body =~ "download.me"
    assert body =~ owner.email
  end

  test "a member without audit:read is forbidden", %{workspace: workspace} do
    member = confirmed_user_fixture()
    membership_fixture(workspace, member, ["admin"])
    conn = log_in_user(build_conn(), member)

    assert_error_sent(403, fn -> get(conn, ~p"/w/audit-host/audit") end)
  end
end
