defmodule HostAppWeb.AdminConsoleTest do
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Dwarpal.{Announcements, Scope, Settings, TestHelpers}

  setup do
    Settings.reset()
    on_exit(&Settings.reset/0)
  end

  defp put_config(overrides) do
    original = Dwarpal.Config.get()
    on_exit(fn -> Dwarpal.Config.load!(original) end)
    Dwarpal.Config.load!(Keyword.merge(original, overrides))
  end

  defp with_role(conn, role) do
    {:ok, user} = Dwarpal.Platform.grant(TestHelpers.confirmed_user_fixture(), role)
    {TestHelpers.log_in_user(conn, user), user}
  end

  defp admin(%{conn: conn}) do
    {conn, user} = with_role(conn, "platform_admin")
    %{conn: conn, admin: user, scope: Scope.for_user(user)}
  end

  @pages ~w(/admin /admin/users /admin/workspaces /admin/workspaces/new /admin/roles
            /admin/general /admin/social /admin/security /admin/email /admin/audit)

  describe "as an administrator" do
    setup :admin

    test "every screen uses the admin frame", %{conn: conn} do
      for page <- @pages do
        {:ok, view, _} = live(conn, page)
        assert has_element?(view, "#admin_layout"), page
        assert has_element?(view, "#back_to_app"), page
      end
    end

    test "the menu lists every screen", %{conn: conn} do
      {:ok, view, _} = live(conn, "/admin")

      for page <- ~w(/admin /admin/users /admin/workspaces /admin/roles /admin/general
                     /admin/social /admin/security /admin/email /admin/audit) do
        assert has_element?(view, ~s(#sidenav a[href="#{page}"])), page
      end
    end

    test "the audit log pages through more events than fit on one", %{conn: conn} do
      for n <- 1..31, do: Dwarpal.Audit.log("test.event_#{n}")

      {:ok, view, _} = live(conn, "/admin/audit")
      view |> element(~s(nav a[aria-label="Page 2"])) |> render_click()

      assert_patched(view, "/admin/audit?page=2")
    end

    test "site details show on signed-out pages", %{conn: conn} do
      {:ok, view, _} = live(conn, "/admin/general")

      view
      |> form("#site_form", %{
        "site" => %{"name" => "Acme Desk", "terms_url" => "https://example.com/terms"}
      })
      |> render_submit()

      assert Settings.get("site.name") == "Acme Desk"

      {:ok, view, _} = live(Phoenix.ConnTest.build_conn(), "/users/confirm")
      assert has_element?(view, ~s(#site_footer a[href="https://example.com/terms"]))
    end

    test "an announcement reaches signed-in pages until taken down", %{conn: conn} do
      {:ok, view, _} = live(conn, "/admin/general")
      view |> form("#announcement_form", %{"message" => "Back at six"}) |> render_submit()

      {:ok, settings, _} = live(conn, "/users/settings")
      assert has_element?(settings, "#announcement_0", "Back at six")

      view |> form("#announcement_form", %{"message" => ""}) |> render_submit()
      assert Announcements.list() == []
    end

    test "security switches and limits are saved", %{conn: conn} do
      {:ok, view, _} = live(conn, "/admin/security")
      before = Settings.get("audit.store_ip")

      view |> element("#setting_audit_store_ip") |> render_click()
      assert Settings.get("audit.store_ip") == !before

      view
      |> form("#setting_lockout_max_attempts", %{"value" => "7"})
      |> render_submit()

      assert Settings.get("lockout.max_attempts") == 7
    end

    test "an email is previewed and sent as a test", %{conn: conn, admin: admin} do
      {:ok, view, _} = live(conn, "/admin/email?template=invitation")
      assert has_element?(view, "#preview_text", "Example Traders")

      view |> element("#send_test_email") |> render_click()
      Swoosh.TestAssertions.assert_email_sent(to: admin.email)
    end

    test "platform roles are given and taken away, and audited", ctx do
      person = TestHelpers.confirmed_user_fixture(%{email: "helper@example.com"})
      {:ok, view, _} = live(ctx.conn, "/admin/roles")

      view
      |> form("#grant_role_form", %{"email" => person.email, "role" => "support"})
      |> render_submit()

      assert has_element?(view, "#staff_#{person.id}", "support")
      refute has_element?(view, "#revoke_#{ctx.admin.id}_platform_admin")

      view |> element("#revoke_#{person.id}_support") |> render_click()
      refute has_element?(view, "#staff_#{person.id}")

      actions = ctx.scope |> Dwarpal.Audit.list_platform() |> Enum.map(& &1.action)
      assert "platform_role.granted" in actions
      assert "platform_role.revoked" in actions
    end

    test "a workspace is created for someone and given a second owner", %{conn: conn} do
      owner = TestHelpers.confirmed_user_fixture()
      second = TestHelpers.confirmed_user_fixture()
      {:ok, view, _} = live(conn, "/admin/workspaces/new")

      {:error, {:live_redirect, %{to: path}}} =
        view
        |> form("#workspace_form", %{
          "workspace" => %{"owner" => owner.email, "name" => "Made For", "slug" => "made-for"}
        })
        |> render_submit()

      {:ok, view, _} = live(conn, path)
      assert has_element?(view, "#member_#{owner.id}", "owner")

      view |> form("#add_owner_form", %{"email" => second.email}) |> render_submit()
      assert has_element?(view, "#member_#{second.id}", "owner")
    end
  end

  test "a read-only operator sees only what they may open", %{conn: conn} do
    {conn, _} = with_role(conn, "support")
    {:ok, view, _} = live(conn, "/admin")

    assert has_element?(view, ~s(#sidenav a[href="/admin/users"]))

    for page <- ~w(/admin/roles /admin/general /admin/social /admin/security /admin/email
                   /admin/audit) do
      refute has_element?(view, ~s(#sidenav a[href="#{page}"])), page
      assert_raise Dwarpal.ForbiddenError, fn -> live(conn, page) end
    end

    assert_raise Dwarpal.ForbiddenError, fn -> live(conn, "/admin/workspaces/new") end
  end

  test "a role cannot be granted beyond the granter's own permissions" do
    put_config(
      platform_roles: [platform_admin: :all, granter: ["platform_roles:manage"], viewer: []]
    )

    {:ok, granter} = Dwarpal.Platform.grant(TestHelpers.confirmed_user_fixture(), "granter")
    scope = Scope.for_user(granter)
    person = TestHelpers.confirmed_user_fixture()

    assert {:ok, _} = Dwarpal.Admin.grant_role(scope, person.email, "viewer")

    assert Dwarpal.Admin.grant_role(scope, person.email, "platform_admin") ==
             {:error, :forbidden}
  end

  test "the app adds its own menu entries, and can keep one frame", %{conn: conn} do
    put_config(
      menu: [admin: {__MODULE__, :extra, []}],
      admin: [layout: :app]
    )

    {conn, _} = with_role(conn, "platform_admin")
    {:ok, view, _} = live(conn, "/admin")
    refute has_element?(view, "#admin_layout")

    put_config(admin: [layout: :admin])
    {:ok, view, _} = live(conn, "/admin")
    assert has_element?(view, ~s(#sidenav a[href="/reports"]))
  end

  def extra(_scope), do: [%{label: "Reports", icon: "hero-chart-pie", href: "/reports"}]
end
