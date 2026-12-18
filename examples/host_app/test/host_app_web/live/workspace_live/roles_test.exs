defmodule HostAppWeb.WorkspaceLive.RolesTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme Traders", slug: "roles-host"})
    %{owner: owner, workspace: workspace}
  end

  test "lists every role with what it grants", %{conn: conn, owner: owner} do
    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/roles-host/roles")

    for name <- Dwarpal.Permissions.role_names() do
      assert has_element?(lv, "#role_#{name}")
    end

    assert has_element?(lv, "#role_owner", "Everything, including permissions added later.")
    assert has_element?(lv, "#role_member", "invoice:read")
  end

  test "searches roles by name and filters by permission", %{conn: conn, owner: owner} do
    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/roles-host/roles")

    lv |> element("#role_search") |> render_change(%{"q" => "memb"})
    assert_patch(lv, ~p"/w/roles-host/roles?q=memb")
    assert has_element?(lv, "#role_member")
    refute has_element?(lv, "#role_owner")

    {:ok, lv, _} =
      live(log_in_user(conn, owner), ~p"/w/roles-host/roles?permission[]=invoice:read")

    assert has_element?(lv, "#role_member")
    assert has_element?(lv, "#applied_filters", "invoice:read")
  end

  test "says so when nothing matches", %{conn: conn, owner: owner} do
    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/roles-host/roles?q=zzz")
    assert render(lv) =~ "No roles match"
  end

  test "marks the roles you hold", %{conn: conn, owner: owner} do
    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/roles-host/roles")

    assert has_element?(lv, "#role_owner", "You")
    refute has_element?(lv, "#role_member", "You")
  end

  test "any member can read it, and it is linked from the members page", %{
    conn: conn,
    workspace: workspace
  } do
    member = confirmed_user_fixture()
    membership_fixture(workspace, member, ["member"])
    conn = log_in_user(conn, member)

    {:ok, lv, _} = live(conn, ~p"/w/roles-host/members")
    assert has_element?(lv, "#roles_link")
    {:ok, _lv, html} = live(conn, ~p"/w/roles-host/roles")
    assert html =~ "What each role can do in Acme Traders."
  end

  test "is closed to people outside the workspace", %{conn: conn} do
    stranger = confirmed_user_fixture()

    assert_raise Dwarpal.Workspaces.NotFoundError, fn ->
      conn |> log_in_user(stranger) |> live(~p"/w/roles-host/roles")
    end
  end
end
