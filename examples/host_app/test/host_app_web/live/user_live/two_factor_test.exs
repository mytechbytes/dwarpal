defmodule HostAppWeb.UserLive.TwoFactorTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Dwarpal.TwoFactor

  defp code(secret_base32),
    do: NimbleTOTP.verification_code(Base.decode32!(secret_base32, padding: false))

  defp enroll(user) do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    {:ok, codes} = TwoFactor.confirm_enrollment(user, code(secret))
    # A code works once, so forget the one enrollment used.
    HostApp.Repo.update_all(Dwarpal.Accounts.UserTotp, set: [last_step: nil])
    {secret, codes}
  end

  describe "setup page" do
    setup :register_and_log_in_user

    test "enrolls, confirms, and shows recovery codes", %{conn: conn, user: user} do
      {:ok, lv, _} = live(conn, ~p"/users/settings/two-factor")

      html = lv |> element("#enable_two_factor") |> render_click()
      assert has_element?(lv, "#two_factor_enroll")
      secret = Regex.run(~r/id="two_factor_secret"[^>]*>([A-Z2-7]+)</, html) |> Enum.at(1)
      assert secret

      lv |> form("#confirm_two_factor_form", totp: %{code: code(secret)}) |> render_submit()

      assert has_element?(lv, "#recovery_codes")
      assert TwoFactor.enabled_for?(user)
    end

    test "a wrong code does not confirm", %{conn: conn, user: user} do
      {:ok, lv, _} = live(conn, ~p"/users/settings/two-factor")
      lv |> element("#enable_two_factor") |> render_click()

      html = lv |> form("#confirm_two_factor_form", totp: %{code: "000000"}) |> render_submit()
      assert html =~ "not valid" or has_element?(lv, "#two_factor_enroll")
      refute TwoFactor.enabled_for?(user)
    end

    test "shows the enabled state and can turn it off", %{conn: conn, user: user} do
      enroll(user)
      {:ok, lv, _} = live(conn, ~p"/users/settings/two-factor")

      assert has_element?(lv, "#two_factor_enabled")
      lv |> element("#disable_two_factor") |> render_click()

      assert has_element?(lv, "#two_factor_idle")
      refute TwoFactor.enabled_for?(user)
    end

    test "is linked from the settings page", %{conn: conn} do
      {:ok, lv, _} = live(conn, ~p"/users/settings/security")
      assert has_element?(lv, "#two_factor_link")
    end
  end

  describe "sign-in challenge" do
    test "password sign-in with two-factor asks for a code, then completes", %{conn: conn} do
      user = Dwarpal.TestHelpers.confirmed_user_fixture()
      {secret, _codes} = enroll(user)

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "email" => user.email,
            "password" => Dwarpal.TestHelpers.valid_user_password()
          }
        })

      assert redirected_to(conn) == ~p"/users/two-factor"
      refute get_session(conn, :user_token)

      conn = conn |> recycle() |> get(~p"/users/two-factor")
      assert html_response(conn, 200) =~ "Two-factor authentication"

      conn =
        conn
        |> recycle()
        |> post(~p"/users/two-factor", %{"two_factor" => %{"code" => code(secret)}})

      assert redirected_to(conn)
      assert get_session(conn, :user_token)
    end

    test "magic-link sign-in with two-factor asks for a code", %{conn: conn} do
      user = Dwarpal.TestHelpers.confirmed_user_fixture()
      enroll(user)
      token = extract_user_token(&Dwarpal.Accounts.deliver_login_instructions(user, &1))

      conn = post(conn, ~p"/users/log-in", %{"user" => %{"token" => token}})

      assert redirected_to(conn) == ~p"/users/two-factor"
      refute get_session(conn, :user_token)
    end

    test "the challenge redirects to log in when nothing is pending", %{conn: conn} do
      conn = get(conn, ~p"/users/two-factor")
      assert redirected_to(conn) == ~p"/users/log-in"
    end
  end

  describe "remember this device" do
    setup do
      user = Dwarpal.TestHelpers.confirmed_user_fixture()
      {secret, _codes} = enroll(user)
      %{user: user, secret: secret, password: Dwarpal.TestHelpers.valid_user_password()}
    end

    defp log_in(conn, user, password),
      do:
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => password}
        })

    test "the challenge offers the remember option", %{conn: conn, user: user, password: password} do
      conn = log_in(conn, user, password)
      conn = conn |> recycle() |> get(~p"/users/two-factor")
      assert html_response(conn, 200) =~ "Remember this device"
    end

    test "a remembered device skips the challenge next time", %{
      conn: conn,
      user: user,
      secret: secret,
      password: password
    } do
      conn = log_in(conn, user, password)
      assert redirected_to(conn) == ~p"/users/two-factor"

      conn =
        conn
        |> recycle()
        |> post(~p"/users/two-factor", %{
          "two_factor" => %{"code" => code(secret), "remember_device" => "true"}
        })

      assert get_session(conn, :user_token)

      conn = conn |> recycle() |> log_in(user, password)
      refute redirected_to(conn) == ~p"/users/two-factor"
      assert get_session(conn, :user_token)
    end

    test "without the option, the next sign-in is challenged again", %{
      conn: conn,
      user: user,
      secret: secret,
      password: password
    } do
      conn = log_in(conn, user, password)

      conn =
        conn
        |> recycle()
        |> post(~p"/users/two-factor", %{"two_factor" => %{"code" => code(secret)}})

      assert get_session(conn, :user_token)

      conn = build_conn() |> log_in(user, password)
      assert redirected_to(conn) == ~p"/users/two-factor"
    end
  end

  describe "after too many wrong codes" do
    test "the person is told why they are back at sign in", %{conn: conn} do
      user = Dwarpal.TestHelpers.confirmed_user_fixture()
      enroll(user)

      credentials = %{
        "email" => user.email,
        "password" => Dwarpal.TestHelpers.valid_user_password()
      }

      conn = post(conn, ~p"/users/log-in", %{"user" => credentials})

      conn =
        Enum.reduce(1..Dwarpal.Settings.get("lockout.max_attempts"), conn, fn _, conn ->
          conn
          |> recycle()
          |> post(~p"/users/two-factor", %{"two_factor" => %{"code" => "000000"}})
        end)

      # The last wrong code locks, and says so at once.
      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Too many wrong codes"

      # So does the next sign-in with the right password.
      conn = build_conn() |> post(~p"/users/log-in", %{"user" => credentials})
      conn = conn |> recycle() |> get(~p"/users/two-factor")

      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Too many wrong codes"
    end
  end

  describe "an earlier error message" do
    setup :register_and_log_in_user

    test "goes away once the retry succeeds", %{conn: conn} do
      {:ok, lv, _} = live(conn, ~p"/users/settings/two-factor")
      html = lv |> element("#enable_two_factor") |> render_click()
      secret = Regex.run(~r/id="two_factor_secret"[^>]*>([A-Z2-7]+)</, html) |> Enum.at(1)

      lv |> form("#confirm_two_factor_form", totp: %{code: "000000"}) |> render_submit()
      assert has_element?(lv, "#flash-error")

      lv |> form("#confirm_two_factor_form", totp: %{code: code(secret)}) |> render_submit()

      assert has_element?(lv, "#recovery_codes")
      refute has_element?(lv, "#flash-error")
    end
  end
end
