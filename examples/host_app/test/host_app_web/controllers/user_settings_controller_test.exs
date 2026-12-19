defmodule HostAppWeb.UserSettingsControllerTest do
  # async: false — several tests toggle runtime settings, whose cache is global.
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.Accounts

  setup :register_and_log_in_user

  setup do
    HostAppWeb.SettingsCache.settle()
    on_exit(&Dwarpal.Settings.reset/0)
  end

  describe "GET /users/settings/export" do
    test "downloads the user's data as a JSON attachment", %{conn: conn, user: user} do
      conn = get(conn, ~p"/users/settings/export")

      assert {"content-disposition", ~s(attachment; filename="account-data.json")} in conn.resp_headers
      assert hd(get_resp_header(conn, "content-type")) =~ "application/json"

      data = Jason.decode!(conn.resp_body)
      assert data["account"]["email"] == user.email
      assert is_list(data["identities"])
    end

    test "is refused when export is turned off", %{conn: conn} do
      Dwarpal.Settings.put("account.export_enabled", false)
      conn = get(conn, ~p"/users/settings/export")
      assert redirected_to(conn) == ~p"/users/settings"
    end
  end

  describe "POST /users/settings/delete" do
    test "schedules deletion and signs the user out", %{conn: conn, user: user} do
      conn = post(conn, ~p"/users/settings/delete")

      assert redirected_to(conn) == ~p"/users/log-in"
      assert Accounts.deletion_scheduled?(Accounts.get_user!(user.id))
      assert Accounts.list_user_sessions(user) == []
    end

    test "is refused when deletion is turned off", %{conn: conn, user: user} do
      Dwarpal.Settings.put("account.deletion_enabled", false)
      conn = post(conn, ~p"/users/settings/delete")

      assert redirected_to(conn) == ~p"/users/settings"
      refute Accounts.deletion_scheduled?(Accounts.get_user!(user.id))
    end

    test "the settings page hides the data section when both toggles are off", %{conn: conn} do
      Dwarpal.Settings.put("account.export_enabled", false)
      Dwarpal.Settings.put("account.deletion_enabled", false)
      {:ok, lv, _html} = live(conn, ~p"/users/settings")

      refute has_element?(lv, "#account_data")
    end
  end

  describe "POST /users/settings/delete/cancel" do
    test "clears a scheduled deletion", %{user: user} do
      {:ok, user, _tokens} = Accounts.request_account_deletion(user)
      assert Accounts.deletion_scheduled?(user)

      # The request signed every session out, so sign back in to cancel.
      conn = build_conn() |> Dwarpal.TestHelpers.log_in_user(user)
      conn = post(conn, ~p"/users/settings/delete/cancel")

      assert redirected_to(conn) == ~p"/users/settings"
      refute Accounts.deletion_scheduled?(Accounts.get_user!(user.id))
    end
  end
end
