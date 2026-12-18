defmodule HostAppWeb.AdminLiveTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Dwarpal.TestHelpers

  defp with_role(conn, role) do
    {:ok, user} = Dwarpal.Platform.grant(TestHelpers.confirmed_user_fixture(), role)
    {TestHelpers.log_in_user(conn, user), user}
  end

  describe "/admin/users" do
    test "an admin searches, suspends and lifts a user", %{conn: conn} do
      {conn, _admin} = with_role(conn, "platform_admin")
      target = TestHelpers.confirmed_user_fixture(%{email: "target@example.com"})

      {:ok, view, _html} = live(conn, "/admin/users")

      render_change(view |> element("#user_search_form"), %{"q" => "target@"})
      assert has_element?(view, "#user_#{target.id}")

      view |> element("#suspend_#{target.id}") |> render_click()
      assert has_element?(view, "#suspended_#{target.id}")

      view |> element("#unsuspend_#{target.id}") |> render_click()
      refute has_element?(view, "#suspended_#{target.id}")
    end

    test "pages by the database, so the total is the real one", %{conn: conn} do
      {conn, _admin} = with_role(conn, "platform_admin")
      for n <- 1..45, do: TestHelpers.confirmed_user_fixture(%{email: "bulk#{n}@paged.test"})

      {:ok, _view, html} = live(conn, "/admin/users?q=paged.test")
      assert html =~ "Showing 1 to 20 of 45"

      {:ok, _view, html} = live(conn, "/admin/users?q=paged.test&page=3")
      assert html =~ "Showing 41 to 45 of 45"
    end

    test "the status filter shows only suspended accounts", %{conn: conn} do
      {conn, admin} = with_role(conn, "platform_admin")
      target = TestHelpers.confirmed_user_fixture(%{email: "target@example.com"})
      {:ok, _} = Dwarpal.Admin.suspend_user(Dwarpal.Scope.for_user(admin), target.id)

      {:ok, view, _html} = live(conn, "/admin/users?status[]=suspended")
      assert has_element?(view, "#user_#{target.id}")
      assert has_element?(view, "#applied_filters", "suspended")
      refute has_element?(view, "#user_#{admin.id}")
    end

    test "an admin resets a user's sign-in", %{conn: conn} do
      {conn, _admin} = with_role(conn, "platform_admin")
      target = TestHelpers.confirmed_user_fixture()

      {:ok, view, _html} = live(conn, "/admin/users")
      assert view |> element("#reset_#{target.id}") |> render_click() =~ "Done."
    end

    test "a read-only operator may view but not act", %{conn: conn} do
      {conn, _support} = with_role(conn, "support")
      target = TestHelpers.confirmed_user_fixture()

      {:ok, view, _html} = live(conn, "/admin/users")

      assert has_element?(view, "#user_search_form")
      assert has_element?(view, "#user_#{target.id}")
      refute has_element?(view, "#suspend_#{target.id}")
      refute has_element?(view, "#reset_#{target.id}")
    end

    test "a plain user is forbidden", %{conn: conn} do
      conn = TestHelpers.log_in_user(conn, TestHelpers.confirmed_user_fixture())

      assert_error_sent(403, fn -> get(conn, "/admin/users") end)
    end
  end

  describe "/admin/workspaces" do
    test "an admin suspends and lifts a workspace", %{conn: conn} do
      owner = TestHelpers.confirmed_user_fixture()
      workspace = TestHelpers.workspace_fixture(owner, %{name: "Acme", slug: "acme"})
      {conn, _admin} = with_role(conn, "platform_admin")

      {:ok, view, _html} = live(conn, "/admin/workspaces")
      assert has_element?(view, "#workspace_#{workspace.id}")

      view |> element("#suspend_ws_#{workspace.id}") |> render_click()
      assert has_element?(view, "#ws_suspended_#{workspace.id}")

      view |> element("#unsuspend_ws_#{workspace.id}") |> render_click()
      refute has_element?(view, "#ws_suspended_#{workspace.id}")
    end
  end
end
