defmodule HostAppWeb.WorkspaceLiveTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias Dwarpal.Workspaces

  describe "home page" do
    test "visitors see the home page", %{conn: conn} do
      assert conn |> get(~p"/") |> html_response(200) =~ "Log in"
    end

    test "a user with no workspace goes to the picker", %{conn: conn} do
      conn = conn |> log_in_user(confirmed_user_fixture()) |> get(~p"/")
      assert redirected_to(conn) == ~p"/workspaces"
    end

    test "a user goes to the workspace they used last", %{conn: conn} do
      user = confirmed_user_fixture()
      workspace = workspace_fixture(user, %{slug: "last-used-co"})
      user = Workspaces.touch_last_used(user, workspace)

      conn = conn |> log_in_user(user) |> get(~p"/")
      assert redirected_to(conn) == "/w/last-used-co"
    end
  end

  describe "picker" do
    test "needs a signed-in user", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/workspaces")
    end

    test "says so when the user has no workspace", %{conn: conn} do
      {:ok, lv, _} = conn |> log_in_user(confirmed_user_fixture()) |> live(~p"/workspaces")
      assert has_element?(lv, "#no_workspaces")
    end

    test "lists only the user's workspaces and marks the last used one", %{conn: conn} do
      user = confirmed_user_fixture()
      mine = workspace_fixture(user, %{slug: "mine-co"})
      workspace_fixture(user, %{slug: "also-mine"})
      workspace_fixture(nil, %{slug: "not-mine"})
      user = Workspaces.touch_last_used(user, mine)

      {:ok, lv, html} = conn |> log_in_user(user) |> live(~p"/workspaces")

      assert has_element?(lv, "#workspace_mine-co")
      assert has_element?(lv, "#workspace_also-mine")
      refute has_element?(lv, "#workspace_not-mine")
      assert html =~ "Last used"
    end
  end

  describe "create" do
    test "creates a workspace, with the URL name following the name", %{conn: conn} do
      user = confirmed_user_fixture()
      {:ok, lv, _} = conn |> log_in_user(user) |> live(~p"/workspaces/new")

      html = lv |> form("#workspace_form", workspace: %{name: "Acme Traders"}) |> render_change()
      assert html =~ "acme-traders"

      lv |> form("#workspace_form", workspace: %{name: "Acme Traders"}) |> render_submit()
      {path, flash} = assert_redirect(lv)

      assert path == "/w/acme-traders"
      assert flash["info"] =~ "created"

      assert Workspaces.get_membership(user, Workspaces.get_workspace_by_slug("acme-traders")).roles ==
               ["owner"]
    end

    test "stops following the name once the URL name is typed", %{conn: conn} do
      {:ok, lv, _} = conn |> log_in_user(confirmed_user_fixture()) |> live(~p"/workspaces/new")

      lv
      |> form("#workspace_form", workspace: %{name: "Acme", slug: "my-own"})
      |> render_change(%{"_target" => ["workspace", "slug"]})

      html = lv |> form("#workspace_form", workspace: %{name: "Acme Traders"}) |> render_change()
      assert html =~ "my-own"
    end

    test "shows errors for a bad or taken URL name", %{conn: conn} do
      workspace_fixture(nil, %{slug: "taken-co"})
      {:ok, lv, _} = conn |> log_in_user(confirmed_user_fixture()) |> live(~p"/workspaces/new")

      html =
        lv |> form("#workspace_form", workspace: %{name: "X", slug: "admin"}) |> render_submit()

      assert html =~ "reserved"

      html =
        lv
        |> form("#workspace_form", workspace: %{name: "X", slug: "taken-co"})
        |> render_submit()

      assert html =~ "has already been taken"
    end

    test "an unverified user is asked to confirm their email first", %{conn: conn} do
      {:ok, lv, _} = conn |> log_in_user(user_fixture()) |> live(~p"/workspaces/new")

      assert has_element?(lv, "#unconfirmed_notice")
      refute has_element?(lv, "#workspace_form")
    end
  end

  describe "workspace pages" do
    setup %{conn: conn} do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "team-co", name: "Team Co"})
      %{conn: log_in_user(conn, owner), owner: owner, workspace: workspace}
    end

    test "the dashboard shows the workspace and remembers it", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      {:ok, lv, _} = live(conn, ~p"/w/team-co")

      assert has_element?(lv, "#workspace_name", "Team Co")
      assert has_element?(lv, "#workspace_settings_link")
      assert Dwarpal.Accounts.get_user!(owner.id).last_workspace_id == workspace.id
    end

    test "the slug is not case sensitive", %{conn: conn} do
      assert {:ok, _, _} = live(conn, "/w/TEAM-CO")
    end

    test "a stranger gets a 404, the same as for a missing workspace", %{workspace: workspace} do
      stranger_conn = log_in_user(build_conn(), confirmed_user_fixture())

      for slug <- [workspace.slug, "nothing-here"] do
        assert_error_sent(404, fn -> get(stranger_conn, "/w/#{slug}") end)
      end
    end

    test "a visitor is sent to log in", %{workspace: workspace} do
      conn = get(build_conn(), "/w/#{workspace.slug}")
      assert redirected_to(conn) == ~p"/users/log-in"
    end

    test "an old slug redirects to the new one", %{conn: conn, owner: owner, workspace: workspace} do
      {:ok, _} =
        Workspaces.update_workspace(workspace_scope(owner, workspace), %{slug: "renamed-co"})

      assert conn |> get("/w/team-co/settings") |> redirected_to(301) == "/w/renamed-co/settings"
    end

    test "settings: a workspace can override and reset a setting (CF-10)", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      scope = workspace_scope(owner, workspace)
      global = Dwarpal.Settings.get("invitations.max_bulk_rows")

      {:ok, lv, _} = live(conn, ~p"/w/team-co/settings/overrides")
      assert has_element?(lv, "#override_invitations-max_bulk_rows")

      lv
      |> form("#override_invitations-max_bulk_rows form", value: "250")
      |> render_submit()

      assert Dwarpal.Settings.get("invitations.max_bulk_rows", scope) == 250

      lv
      |> element("#override_invitations-max_bulk_rows button", "Use default")
      |> render_click()

      assert Dwarpal.Settings.get("invitations.max_bulk_rows", scope) == global
    end

    test "settings: saving changes the name and logo", %{conn: conn, workspace: workspace} do
      {:ok, lv, _} = live(conn, ~p"/w/team-co/settings")
      lv |> element("#edit_details") |> render_click()

      lv
      |> form("#workspace_settings_form",
        workspace: %{name: "Team Renamed", logo_url: "https://example.com/l.png"}
      )
      |> render_submit()

      {path, flash} = assert_redirect(lv)
      assert path == "/w/team-co/settings"
      assert flash["info"] =~ "saved"

      updated = Workspaces.get_workspace(workspace.id)
      assert {updated.name, updated.logo_url} == {"Team Renamed", "https://example.com/l.png"}
    end

    test "settings: changing the URL name moves to the new address", %{conn: conn, owner: owner} do
      {:ok, lv, _} = live(conn, ~p"/w/team-co/settings")
      lv |> element("#edit_details") |> render_click()

      lv |> form("#workspace_settings_form", workspace: %{slug: "team-new"}) |> render_submit()
      {path, _} = assert_redirect(lv)
      assert path == "/w/team-new/settings"

      assert {:redirect, "team-new"} = Workspaces.load_scope(owner, "team-co")
      assert {:ok, _, _} = live(conn, "/w/team-new/settings")
    end

    test "settings: validates while typing and shows errors on save", %{conn: conn} do
      {:ok, lv, _} = live(conn, ~p"/w/team-co/settings")
      lv |> element("#edit_details") |> render_click()

      assert lv |> form("#workspace_settings_form", workspace: %{slug: "ab"}) |> render_change() =~
               "at least 3"

      assert lv |> form("#workspace_settings_form", workspace: %{name: ""}) |> render_submit() =~
               "can&#39;t be blank"
    end

    test "settings: a member without settings:edit gets a 403 and no link", %{
      workspace: workspace
    } do
      viewer = confirmed_user_fixture()
      membership_fixture(workspace, viewer, ["viewer"])
      conn = log_in_user(build_conn(), viewer)

      {:ok, dash, _} = live(conn, ~p"/w/team-co")
      refute has_element?(dash, "#workspace_settings_link")

      assert_error_sent(403, fn -> get(conn, ~p"/w/team-co/settings") end)
    end

    test "settings: an admin has the link and the page", %{workspace: workspace} do
      admin = confirmed_user_fixture()
      membership_fixture(workspace, admin, ["admin"])
      conn = log_in_user(build_conn(), admin)

      {:ok, dash, _} = live(conn, ~p"/w/team-co")
      assert has_element?(dash, "#workspace_settings_link")
      assert {:ok, _, _} = live(conn, ~p"/w/team-co/settings")
    end

    test "settings: an open page closes when the user is demoted", %{
      owner: owner,
      workspace: workspace
    } do
      admin = confirmed_user_fixture()
      membership_fixture(workspace, admin, ["admin"])
      {:ok, lv, _} = live(log_in_user(build_conn(), admin), ~p"/w/team-co/settings")

      {:ok, _} =
        Dwarpal.Members.change_roles(workspace_scope(owner, workspace), admin.id, ["viewer"])

      {path, flash} = assert_redirect(lv)
      assert path == "/w/team-co"
      assert flash["error"] =~ "no longer have access"
    end

    test "dashboard: the settings link disappears when the user is demoted", %{
      owner: owner,
      workspace: workspace
    } do
      admin = confirmed_user_fixture()
      membership_fixture(workspace, admin, ["admin"])
      {:ok, lv, _} = live(log_in_user(build_conn(), admin), ~p"/w/team-co")
      assert has_element?(lv, "#workspace_settings_link")

      {:ok, _} =
        Dwarpal.Members.change_roles(workspace_scope(owner, workspace), admin.id, ["viewer"])

      # The page is still open, with the new permissions.
      refute render(lv) =~ "workspace_settings_link"
    end

    test "an open page closes when the user is removed", %{owner: owner, workspace: workspace} do
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["member"])
      {:ok, lv, _} = live(log_in_user(build_conn(), member), ~p"/w/team-co")

      {:ok, _} = Dwarpal.Members.remove(workspace_scope(owner, workspace), member.id)

      {path, flash} = assert_redirect(lv)
      assert path == "/"
      assert flash["error"] =~ "no longer a member"

      assert_error_sent(404, fn -> get(log_in_user(build_conn(), member), ~p"/w/team-co") end)
    end

    test "settings: the owner deletes the workspace (WS-10)", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      {:ok, lv, _} = live(conn, ~p"/w/team-co/settings/danger")
      assert has_element?(lv, "#delete_workspace")

      lv |> element("#delete_workspace") |> render_click()

      {path, flash} = assert_redirect(lv)
      assert path == ~p"/workspaces"
      assert flash["info"] =~ "deleted"

      # It is hidden and no longer resolves.
      assert :error = Workspaces.load_scope(owner, workspace.slug)
      assert_error_sent(404, fn -> get(conn, ~p"/w/team-co") end)
    end

    test "settings: an admin cannot delete (no button, no permission)", %{workspace: workspace} do
      admin = confirmed_user_fixture()
      membership_fixture(workspace, admin, ["admin"])
      conn = log_in_user(build_conn(), admin)

      {:ok, lv, _} = live(conn, ~p"/w/team-co/settings/danger")
      refute has_element?(lv, "#delete_workspace")

      scope = workspace_scope(admin, workspace)
      assert {:error, :forbidden} = Workspaces.soft_delete_workspace(scope)
    end

    test "a suspended workspace is refused with a 403 (WS-10)", %{
      conn: conn,
      workspace: workspace
    } do
      {:ok, operator} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
      {:ok, _} = Workspaces.suspend_workspace(Dwarpal.Scope.for_user(operator), workspace.id)

      assert_error_sent(403, fn -> get(conn, ~p"/w/team-co") end)
      assert_error_sent(403, fn -> get(conn, ~p"/w/team-co/settings") end)
    end
  end

  describe "picker: restore (WS-10)" do
    test "the owner restores a soft-deleted workspace", %{conn: conn} do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "gone-co", name: "Gone Co"})
      {:ok, _} = Workspaces.soft_delete_workspace(workspace_scope(owner, workspace))
      conn = log_in_user(conn, owner)

      {:ok, lv, _} = live(conn, ~p"/workspaces")
      refute has_element?(lv, "#workspace_gone-co")
      assert has_element?(lv, "#deleted_workspace_gone-co")

      lv |> element("#deleted_workspace_gone-co button") |> render_click()

      refute has_element?(lv, "#deleted_workspace_gone-co")
      assert has_element?(lv, "#workspace_gone-co")
      assert {:ok, _} = Workspaces.load_scope(owner, "gone-co")
    end
  end
end
