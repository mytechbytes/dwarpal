defmodule HostAppWeb.WorkspaceLive.AuditTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers
  import Ecto.Query, only: [where: 2]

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

  test "pages past the old 500-event cap, with the real total", %{
    conn: conn,
    workspace: workspace
  } do
    for _ <- 1..505, do: Audit.log("deep.event", workspace: workspace)

    {:ok, lv, html} = live(conn, ~p"/w/audit-host/audit?action=deep.event")
    assert html =~ "Showing 1 to 20 of 505"
    assert has_element?(lv, ~s(a[aria-label="Page 26"]))

    {:ok, _lv, html} = live(conn, ~p"/w/audit-host/audit?action=deep.event&page=26")
    assert html =~ "Showing 501 to 505 of 505"

    # A page past the end is brought back to the last one.
    {:ok, _lv, html} = live(conn, ~p"/w/audit-host/audit?action=deep.event&page=99")
    assert html =~ "Showing 501 to 505 of 505"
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

  test "shows and filters times in the viewer's saved time zone",
       %{conn: conn, workspace: workspace, owner: owner} do
    {:ok, _} = Dwarpal.Accounts.update_user_profile(owner, %{time_zone: "Asia/Kolkata"})
    :ok = Audit.log("zoned.event", workspace: workspace, actor: owner)
    event = HostApp.Repo.one!(where(Dwarpal.Audit.Event, action: "zoned.event"))

    # 01:30 on 1 April in Kolkata, still 31 March in UTC.
    HostApp.Repo.update_all(where(Dwarpal.Audit.Event, id: ^event.id),
      set: [inserted_at: ~U[2026-03-31 20:00:00Z]]
    )

    {:ok, lv, _} =
      live(conn, ~p"/w/audit-host/audit?action=zoned.event&since=2026-04-01&until=2026-04-01")

    assert has_element?(
             lv,
             ~s(time#event_time_#{event.id}[data-zone="Asia/Kolkata"][datetime="2026-03-31T20:00:00Z"])
           )

    csv =
      conn
      |> get(~p"/w/audit-host/audit/export.csv?since=2026-04-01&until=2026-04-01")
      |> response(200)

    assert csv =~ "zoned.event"
  end
end
