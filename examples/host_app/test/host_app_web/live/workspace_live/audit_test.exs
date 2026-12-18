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

    lv |> form("#audit_filter_form", %{"action" => "alpha.event"}) |> render_submit()
    assert_patched(lv, ~p"/w/audit-host/audit?action=alpha.event")
    assert render(lv) =~ "alpha.event"
    refute render(lv) =~ "beta.event"

    # The filter shows as a chip, and removing it brings the other events back.
    assert has_element?(lv, "#applied_filters", "alpha.event")
    lv |> element("#applied_filters button[aria-label^='Remove all']") |> render_click()
    assert render(lv) =~ "beta.event"
  end

  test "pages the log and keeps the filters in the address", %{
    conn: conn,
    workspace: workspace,
    owner: owner
  } do
    for n <- 1..25,
        do: Audit.log("bulk.event", workspace: workspace, actor: owner, metadata: %{n: n})

    {:ok, lv, _html} = live(conn, ~p"/w/audit-host/audit?action=bulk.event")
    assert has_element?(lv, "nav[aria-label='Pagination']")
    assert render(lv) =~ "Showing 1 to 20 of 25"

    {:ok, _lv, html} = live(conn, ~p"/w/audit-host/audit?action=bulk.event&page=2")
    assert html =~ "Showing 21 to 25 of 25"
  end

  test "the CSV export link carries the current filters", %{
    conn: conn,
    workspace: workspace,
    owner: owner
  } do
    Audit.log("alpha.event", workspace: workspace, actor: owner)

    {:ok, lv, _html} = live(conn, ~p"/w/audit-host/audit")
    lv |> form("#audit_filter_form", %{"action" => "alpha.event"}) |> render_submit()
    assert_patched(lv, ~p"/w/audit-host/audit?action=alpha.event")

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
