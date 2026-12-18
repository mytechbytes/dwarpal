defmodule HostAppWeb.UserLive.LoginTest do
  use HostAppWeb.ConnCase, async: true

  alias Dwarpal.Accounts

  describe "the login page" do
    test "renders", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/log-in")
      assert html =~ "Log in"
      assert html =~ "Forgot your password?"
      assert html =~ "Email me a login link"
    end

    test "lets a visitor type their email", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      # An empty scope is not a signed-in user, so the field must be editable.
      refute has_element?(lv, "#login_form_password_email[readonly]")
      refute has_element?(lv, "#login_form_magic_email[readonly]")
    end

    test "redirects signed-in users away", %{conn: conn} do
      user = confirmed_user_fixture()

      assert {:error, {:redirect, %{to: "/"}}} =
               conn |> log_in_user(user) |> live(~p"/users/log-in")
    end
  end

  describe "password sign-in" do
    test "signs in and lands on the home page", %{conn: conn} do
      user = confirmed_user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == ~p"/"
      assert get_session(conn, :user_token)
      assert conn |> get(~p"/workspaces") |> html_response(200) =~ user.email
    end

    test "an unverified user can sign in with a password", %{conn: conn} do
      user = user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == ~p"/"
    end

    test "remember me sets a long-lived cookie", %{conn: conn} do
      user = confirmed_user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "email" => user.email,
            "password" => valid_user_password(),
            "remember_me" => "true"
          }
        })

      assert conn.resp_cookies["_dwarpal_remember_me"].max_age == 60 * 24 * 60 * 60
    end

    test "a wrong password shows one message and keeps the email", %{conn: conn} do
      user = confirmed_user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => "wrong password!!"}
        })

      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Invalid email or password"
      refute get_session(conn, :user_token)

      {:ok, _lv, html} = live(conn, ~p"/users/log-in")
      assert html =~ user.email
    end

    test "an unknown email gets the same message", %{conn: conn} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => "nobody@example.com", "password" => "whatever it is"}
        })

      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Invalid email or password"
    end

    test "returns to the page the user was sent from", %{conn: conn} do
      user = confirmed_user_fixture()
      conn = get(conn, ~p"/users/settings")
      assert redirected_to(conn) == ~p"/users/log-in"

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == ~p"/users/settings"
    end
  end

  describe "magic link sign-in" do
    test "sends a link for a known email", %{conn: conn} do
      user = confirmed_user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      {:ok, _lv, html} =
        lv
        |> element("#login_form_magic")
        |> render_submit(%{"user" => %{"email" => user.email}})
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "If your email is in our system"
      email = user.email
      assert_received {:email, %{to: [{"", ^email}], subject: "Your sign-in link"}}
    end

    test "says the same for an unknown email and sends nothing", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      {:ok, _lv, html} =
        lv
        |> element("#login_form_magic")
        |> render_submit(%{"user" => %{"email" => "nobody@example.com"}})
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "If your email is in our system"
      refute_received {:email, _}
    end

    test "the link page needs a click, then signs the user in once", %{conn: conn} do
      user = user_fixture()
      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))

      {:ok, lv, html} = live(conn, ~p"/users/log-in/#{token}")
      assert html =~ user.email

      form = form(lv, "#magic_link_form")
      conn = submit_form(form, conn)

      assert redirected_to(conn) == ~p"/"
      assert get_session(conn, :user_token)
      assert Accounts.confirmed?(Accounts.get_user!(user.id))

      # Used once: a second try is turned away.
      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               live(build_conn(), ~p"/users/log-in/#{token}")
    end

    test "rejects a bad token", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/users/log-in", flash: flash}}} =
               live(conn, ~p"/users/log-in/not-a-real-token")

      assert flash["error"] =~ "invalid or it has expired"
    end

    test "posting a used token is refused", %{conn: conn} do
      user = confirmed_user_fixture()
      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))
      {:ok, _} = Accounts.login_user_by_magic_link(token)

      conn = post(conn, ~p"/users/log-in", %{"user" => %{"token" => token}})
      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "invalid or it has expired"
    end
  end

  describe "log out" do
    setup :register_and_log_in_user

    test "ends this session", %{conn: conn} do
      token = get_session(conn, :user_token)
      conn = delete(conn, ~p"/users/log-out")

      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :user_token)
      refute Accounts.get_user_by_session_token(token)
    end

    test "all devices ends every session", %{conn: conn, user: user} do
      other = Accounts.generate_user_session_token(user)
      conn = delete(conn, ~p"/users/log-out?all=true")

      assert redirected_to(conn) == ~p"/"
      refute Accounts.get_user_by_session_token(other)
    end

    @tag :remember_me
    test "clears the remember me cookie", %{conn: conn} do
      conn = delete(conn, ~p"/users/log-out")
      assert conn.resp_cookies["_dwarpal_remember_me"].max_age == 0
    end
  end
end
