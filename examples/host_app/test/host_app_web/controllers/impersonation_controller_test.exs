defmodule HostAppWeb.ImpersonationControllerTest do
  # async: false — turns the impersonation setting on, whose cache is global.
  use HostAppWeb.ConnCase, async: false

  setup do
    Dwarpal.Settings.put("impersonation.enabled", true)
    HostAppWeb.SettingsCache.settle()
    on_exit(&Dwarpal.Settings.reset/0)

    {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    target = confirmed_user_fixture()
    %{admin: admin, target: target}
  end

  describe "POST /impersonate/:user_id" do
    test "starts impersonating, and the banner then shows on a page", %{
      conn: conn,
      admin: admin,
      target: target
    } do
      conn = conn |> log_in_user(admin) |> post(~p"/impersonate/#{target.id}")
      assert redirected_to(conn) == "/"
      assert get_session(conn, "dwarpal_impersonation")["user_id"] == target.id

      # Follow on to a page: the current scope is the target, and the banner
      # names them with a way out.
      conn = conn |> recycle() |> get(~p"/workspaces")
      html = html_response(conn, 200)
      assert html =~ "You are viewing the app as #{target.email}"
      assert html =~ "Stop impersonating"
    end

    test "is refused for a user without the permission", %{conn: conn, target: target} do
      plain = confirmed_user_fixture()
      conn = log_in_user(conn, plain)

      assert_error_sent 403, fn ->
        post(conn, ~p"/impersonate/#{target.id}")
      end
    end

    test "is turned away when impersonation is off", %{conn: conn, admin: admin, target: target} do
      Dwarpal.Settings.put("impersonation.enabled", false)
      conn = conn |> log_in_user(admin) |> post(~p"/impersonate/#{target.id}")

      assert redirected_to(conn) == ~p"/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "turned off"
      refute get_session(conn, "dwarpal_impersonation")
    end

    test "refuses impersonating another platform operator", %{conn: conn, admin: admin} do
      {:ok, support} = Dwarpal.Platform.grant(confirmed_user_fixture(), "support")
      conn = conn |> log_in_user(admin) |> post(~p"/impersonate/#{support.id}")

      assert redirected_to(conn) == ~p"/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "another platform operator"
    end
  end

  describe "DELETE /impersonation" do
    test "leaves the impersonation and restores the operator", %{
      conn: conn,
      admin: admin,
      target: target
    } do
      conn = conn |> log_in_user(admin) |> post(~p"/impersonate/#{target.id}")
      assert get_session(conn, "dwarpal_impersonation")

      conn = conn |> recycle() |> delete(~p"/impersonation")
      assert redirected_to(conn) == "/"
      refute get_session(conn, "dwarpal_impersonation")

      # Back to the operator: no banner on the next page.
      conn = conn |> recycle() |> get(~p"/workspaces")
      refute html_response(conn, 200) =~ "You are viewing the app as"
    end
  end
end
