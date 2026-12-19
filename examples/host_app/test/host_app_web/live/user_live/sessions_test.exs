defmodule HostAppWeb.UserLive.SessionsTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Dwarpal.Accounts

  setup :register_and_log_in_user

  test "lists the device you are on", %{conn: conn} do
    {:ok, lv, html} = live(conn, ~p"/users/sessions")

    assert html =~ "Your devices and sessions"
    assert has_element?(lv, "#sessions", "This device")
  end

  test "records the browser and address at sign in", %{user: user} do
    conn =
      build_conn()
      |> Map.put(:remote_ip, {203, 0, 113, 9})
      |> put_req_header("user-agent", "Mozilla/5.0 (X11; Linux x86_64) Firefox/127.0")
      |> post(~p"/users/log-in", %{
        "user" => %{
          "email" => user.email,
          "password" => Dwarpal.TestHelpers.valid_user_password()
        }
      })

    assert redirected_to(conn)
    {:ok, lv, _} = conn |> recycle() |> live(~p"/users/sessions")

    assert has_element?(lv, "#sessions", "Firefox on Linux")
    assert has_element?(lv, "#sessions", "203.0.113.9")
  end

  describe "another device" do
    setup %{user: user} do
      other =
        Accounts.generate_user_session_token(user,
          user_agent: "Chrome/126 (Macintosh; Intel Mac OS X)",
          ip: "198.51.100.4"
        )

      %{other: other}
    end

    test "can be signed out", %{conn: conn, user: user, other: other} do
      {:ok, lv, _} = live(conn, ~p"/users/sessions")
      assert has_element?(lv, "#sessions", "Chrome on macOS")

      [%{id: id}] =
        Enum.reject(Accounts.list_user_sessions(user, other), &(&1.device != "Chrome on macOS"))

      html = lv |> element("#revoke_#{id}") |> render_click()

      assert html =~ "Device signed out."
      refute has_element?(lv, "#session_#{id}")
      assert Accounts.get_user_by_session_token(other) == nil
    end

    test "cannot be signed out twice", %{conn: conn, user: user, other: other} do
      {:ok, lv, _} = live(conn, ~p"/users/sessions")

      [%{id: id}] =
        Enum.reject(Accounts.list_user_sessions(user, other), &(&1.device != "Chrome on macOS"))

      Accounts.revoke_user_session(user, id)
      html = render_click(lv, "revoke", %{"id" => id})

      assert html =~ "That session is already gone."
    end

    test "has no sign out button for the current device", %{conn: conn, user: user} do
      {:ok, lv, _} = live(conn, ~p"/users/sessions")
      current = Enum.find(Accounts.list_user_sessions(user), &(&1.device == nil))
      assert current
      refute has_element?(lv, "#revoke_#{current.id}")
    end

    test "sign out all other devices keeps this one", %{conn: conn, user: user, other: other} do
      {:ok, lv, _} = live(conn, ~p"/users/sessions")
      assert has_element?(lv, "#revoke_others")

      html = lv |> element("#revoke_others") |> render_click()

      assert html =~ "Signed out of your other devices."
      assert Accounts.get_user_by_session_token(other) == nil
      assert [_only_this_one] = Accounts.list_user_sessions(user)
      refute has_element?(lv, "#revoke_others")
    end
  end

  test "searches and filters the list, with chips", %{conn: conn, user: user} do
    Accounts.generate_user_session_token(user,
      user_agent: "Chrome/126 (Macintosh; Intel Mac OS X)",
      ip: "198.51.100.4"
    )

    {:ok, lv, _} = live(conn, ~p"/users/sessions?device[]=other")
    assert has_element?(lv, "#sessions", "Chrome on macOS")
    refute has_element?(lv, "#sessions", "This device")
    assert has_element?(lv, "#applied_filters", "Other devices")

    lv |> element("#session_search") |> render_change(%{"q" => "nothing-like-this"})
    assert_patch(lv, ~p"/users/sessions?device[]=other&q=nothing-like-this")
    assert render(lv) =~ "No sessions match"
  end

  test "has no sign out all other devices button when alone", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/users/sessions")
    refute has_element?(lv, "#revoke_others")
  end

  test "is linked from the settings page", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/users/settings")
    assert has_element?(lv, "a[href='/users/sessions']", "Sessions & devices")
  end

  test "needs a signed-in user" do
    assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(build_conn(), ~p"/users/sessions")
  end
end
