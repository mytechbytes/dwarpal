defmodule HostAppWeb.AppsLiveTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias Dwarpal.{Apps, Tenant}
  alias HostApp.Invoices
  alias HostApp.Invoices.Invoice
  alias HostApp.Repo

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme Traders", slug: "apps-host"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp add(workspace, roles) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user, roles)
    user
  end

  describe "apps page" do
    test "lists the apps with their state", %{conn: conn, owner: owner} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host/apps")

      assert has_element?(lv, "#app_invoices", "On")
      assert has_element?(lv, "#app_reports", "Off")
    end

    test "searches and filters by status", %{conn: conn, owner: owner} do
      conn = log_in_user(conn, owner)

      {:ok, lv, _} = live(conn, ~p"/w/apps-host/apps?status[]=off")
      assert has_element?(lv, "#app_reports")
      refute has_element?(lv, "#app_invoices")
      assert has_element?(lv, "#applied_filters", "Off")

      lv |> element("#app_search") |> render_change(%{"q" => "inv"})
      assert_patch(lv, ~p"/w/apps-host/apps?q=inv&status[]=off")
      assert render(lv) =~ "No apps match"
    end

    test "an owner switches apps on and off", %{conn: conn, owner: owner, workspace: workspace} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host/apps")

      lv |> element("#app_reports button") |> render_click()
      assert render(lv) =~ "Reports is now on."
      assert has_element?(lv, "#app_reports", "On")
      assert Apps.enabled?(workspace_scope(owner, workspace), :reports)

      lv |> element("#app_invoices button") |> render_click()
      assert render(lv) =~ "Invoices is now off."
      refute Apps.enabled?(workspace_scope(owner, workspace), :invoices)
    end

    test "needs apps:manage", %{conn: conn, workspace: workspace} do
      member = add(workspace, ["member"])

      assert_raise Dwarpal.ForbiddenError, fn ->
        conn |> log_in_user(member) |> live(~p"/w/apps-host/apps")
      end
    end

    test "an admin can open it", %{conn: conn, workspace: workspace} do
      admin = add(workspace, ["admin"])
      assert {:ok, _lv, _} = conn |> log_in_user(admin) |> live(~p"/w/apps-host/apps")
    end

    test "an unknown app is refused", %{conn: conn, owner: owner} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host/apps")

      assert render_click(lv, "toggle", %{"id" => "nope", "to" => "true"}) =~ "does not exist"
    end

    test "an app outside the plan is refused (AP-03)", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      {:ok, _} = Dwarpal.Plans.put(workspace, apps: ["invoices"])
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host/apps")

      assert lv |> element("#app_reports button") |> render_click() =~
               "not included in the"

      assert has_element?(lv, "#app_reports", "Off")
    end
  end

  describe "an app's routes" do
    test "work while the app is on", %{conn: conn, owner: owner} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host/invoices")
      assert has_element?(lv, "#no_invoices")
    end

    test "show a clear page once the app is switched off", %{
      conn: conn,
      owner: owner,
      scope: scope
    } do
      {:ok, _} = Apps.disable(scope, :invoices)

      assert_raise Dwarpal.Apps.NotEnabledError, ~r/Invoices app is not enabled/, fn ->
        conn |> log_in_user(owner) |> live(~p"/w/apps-host/invoices")
      end

      {status, _headers, body} =
        assert_error_sent(403, fn ->
          conn |> log_in_user(owner) |> get(~p"/w/apps-host/invoices")
        end)

      assert status == 403
      assert body =~ "Invoices is not enabled for this workspace"
      assert body =~ "switch it on"
    end

    test "an app that is off by default stays off until switched on", %{
      conn: conn,
      owner: owner,
      scope: scope
    } do
      assert_raise Dwarpal.Apps.NotEnabledError, ~r/Reports/, fn ->
        conn |> log_in_user(owner) |> live(~p"/w/apps-host/reports")
      end

      {:ok, _} = Apps.enable(scope, :reports)
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host/reports")
      assert has_element?(lv, "#reports_page")
    end

    test "being allowed in the app is not enough without its permission", %{
      conn: conn,
      workspace: workspace,
      scope: scope
    } do
      {:ok, _} = Apps.enable(scope, :reports)
      member = add(workspace, ["member"])

      assert_raise Dwarpal.ForbiddenError, fn ->
        conn |> log_in_user(member) |> live(~p"/w/apps-host/reports")
      end
    end

    test "an app that is off in one workspace is on in another", %{
      conn: conn,
      owner: owner,
      scope: scope
    } do
      other = workspace_fixture(owner, %{slug: "apps-other"})
      {:ok, _} = Apps.disable(scope, :invoices)

      assert {:ok, _lv, _} = conn |> log_in_user(owner) |> live(~p"/w/#{other.slug}/invoices")
    end

    test "an open page is sent away when its app is switched off", %{
      conn: conn,
      owner: owner,
      scope: scope
    } do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host/invoices")

      {:ok, _} = Apps.disable(scope, :invoices)

      {path, flash} = assert_redirect(lv)
      assert path == "/w/apps-host"
      assert flash["error"] =~ "switched off"
    end
  end

  describe "dashboard" do
    test "shows links only for apps that are on", %{conn: conn, owner: owner, scope: scope} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host")

      assert has_element?(lv, "#invoices_link")
      refute has_element?(lv, "#reports_link")
      assert has_element?(lv, "#apps_link")

      {:ok, _} = Apps.enable(scope, :reports)
      {:ok, _} = Apps.disable(scope, :invoices)

      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host")
      refute has_element?(lv, "#invoices_link")
      assert has_element?(lv, "#reports_link")
    end

    test "an open dashboard follows the switch", %{conn: conn, owner: owner, scope: scope} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host")
      refute has_element?(lv, "#reports_link")

      {:ok, _} = Apps.enable(scope, :reports)

      # The page reloads its scope when told, so the link shows up.
      assert render_async_message(lv) =~ "reports_link"
    end

    test "a member without apps:manage sees no Apps link", %{conn: conn, workspace: workspace} do
      member = add(workspace, ["member"])
      {:ok, lv, _} = conn |> log_in_user(member) |> live(~p"/w/apps-host")
      refute has_element?(lv, "#apps_link")
    end

    defp render_async_message(lv), do: render(lv)
  end

  describe "invoices" do
    test "a member adds an invoice", %{conn: conn, workspace: workspace} do
      member = add(workspace, ["member"])
      {:ok, lv, _} = conn |> log_in_user(member) |> live(~p"/w/apps-host/invoices")

      html =
        lv
        |> form("#invoice_form",
          invoice: %{number: "INV-1", customer: "Zed", amount_cents: "12550"}
        )
        |> render_submit()

      assert html =~ "Invoice added."
      assert html =~ "INV-1"
      assert html =~ "125.50"
    end

    test "shows errors, including a number used twice in the workspace", %{
      conn: conn,
      owner: owner
    } do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/apps-host/invoices")
      attrs = %{number: "INV-1", customer: "Zed", amount_cents: "100"}

      lv |> form("#invoice_form", invoice: attrs) |> render_submit()

      assert lv |> form("#invoice_form", invoice: attrs) |> render_submit() =~
               "has already been taken"

      assert lv
             |> form("#invoice_form",
               invoice: %{number: "INV-2", customer: "Zed", amount_cents: "0"}
             )
             |> render_change() =~ "must be greater than 0"
    end

    test "a viewer sees invoices but has no form", %{
      conn: conn,
      workspace: workspace,
      scope: scope
    } do
      {:ok, _} =
        Invoices.create_invoice(scope, %{number: "INV-9", customer: "Zed", amount_cents: 5})

      viewer = add(workspace, ["viewer"])

      {:ok, lv, html} = conn |> log_in_user(viewer) |> live(~p"/w/apps-host/invoices")
      assert html =~ "INV-9"
      refute has_element?(lv, "#invoice_form")

      assert_raise Dwarpal.ForbiddenError, fn ->
        Invoices.create_invoice(workspace_scope(viewer, workspace), %{
          number: "X",
          customer: "y",
          amount_cents: 1
        })
      end
    end
  end

  describe "isolation through the LiveView, as the app's database role" do
    setup %{owner: owner, scope: scope} do
      other_owner = confirmed_user_fixture()
      other = workspace_fixture(other_owner, %{slug: "apps-secret"})
      other_scope = workspace_scope(other_owner, other)

      {:ok, _} =
        Invoices.create_invoice(scope, %{number: "MINE-1", customer: "Zed", amount_cents: 100})

      {:ok, _} =
        Invoices.create_invoice(other_scope, %{
          number: "SECRET-1",
          customer: "Q",
          amount_cents: 999
        })

      # From here on every query runs as the restricted role, as in production.
      Repo.query!("SET LOCAL ROLE #{Dwarpal.Migration.app_role()}")
      %{other: other, other_owner: other_owner, owner: owner}
    end

    test "a page lists only its own workspace's invoices", %{conn: conn, owner: owner} do
      {:ok, lv, html} = conn |> log_in_user(owner) |> live(~p"/w/apps-host/invoices")

      assert html =~ "MINE-1"
      refute html =~ "SECRET-1"
      assert has_element?(lv, "li", "MINE-1")
    end

    test "another workspace's page is a 404 for a user who is not in it", %{
      conn: conn,
      owner: owner
    } do
      assert_raise Dwarpal.Workspaces.NotFoundError, fn ->
        conn |> log_in_user(owner) |> live(~p"/w/apps-secret/invoices")
      end
    end

    test "even a query with no workspace filter sees one workspace", %{
      workspace: workspace,
      other: other
    } do
      assert {:ok, [%{number: "MINE-1"}]} =
               Tenant.transaction(workspace.id, fn -> Repo.all(Invoice) end)

      assert {:ok, [%{number: "SECRET-1"}]} =
               Tenant.transaction(other.id, fn -> Repo.all(Invoice) end)

      assert Repo.all(Invoice) == []
    end

    test "the database refuses a row for another workspace", %{workspace: workspace, other: other} do
      assert_raise Postgrex.Error, ~r/row-level security/, fn ->
        Tenant.transaction(workspace.id, fn ->
          Repo.insert!(%Invoice{
            workspace_id: other.id,
            number: "X",
            customer: "y",
            amount_cents: 1
          })
        end)
      end
    end

    test "a switched-off app also works under the restricted role", %{
      conn: conn,
      owner: owner,
      scope: scope
    } do
      {:ok, _} = Apps.disable(scope, :invoices)

      assert_raise Dwarpal.Apps.NotEnabledError, fn ->
        conn |> log_in_user(owner) |> live(~p"/w/apps-host/invoices")
      end
    end
  end
end
