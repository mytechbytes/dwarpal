defmodule HostAppWeb.UserLive.ResetPasswordTest do
  use HostAppWeb.ConnCase, async: true

  alias Dwarpal.Accounts

  describe "forgot password" do
    test "sends a reset link for a known email", %{conn: conn} do
      user = confirmed_user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/reset-password")

      lv |> form("#reset_password_form", user: %{email: user.email}) |> render_submit()
      flash = assert_redirect(lv, ~p"/")

      assert flash["info"] =~ "If your email is in our system"
      email = user.email
      assert_received {:email, %{to: [{"", ^email}], subject: "Reset your password"}}
    end

    test "says the same for an unknown email", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/reset-password")

      lv |> form("#reset_password_form", user: %{email: "nobody@example.com"}) |> render_submit()
      flash = assert_redirect(lv, ~p"/")

      assert flash["info"] =~ "If your email is in our system"
      refute_received {:email, _}
    end
  end

  describe "reset password" do
    setup do
      user = confirmed_user_fixture()
      token = extract_user_token(&Accounts.deliver_user_reset_password_instructions(user, &1))
      %{user: user, token: token}
    end

    test "renders the form for a valid token", %{conn: conn, token: token} do
      {:ok, _lv, html} = live(conn, ~p"/users/reset-password/#{token}")
      assert html =~ "Reset password"
    end

    test "an invalid token redirects", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/users/reset-password", flash: flash}}} =
               live(conn, ~p"/users/reset-password/bad-token")

      assert flash["error"] =~ "invalid or it has expired"
    end

    test "validates while typing", %{conn: conn, token: token} do
      {:ok, lv, _html} = live(conn, ~p"/users/reset-password/#{token}")

      html =
        lv
        |> element("#reset_password_form")
        |> render_change(user: %{"password" => "short", "password_confirmation" => "other"})

      assert html =~ "should be at least 12 character(s)"
      assert html =~ "does not match password"
    end

    test "resets the password and signs out other sessions", %{
      conn: conn,
      user: user,
      token: token
    } do
      session = Accounts.generate_user_session_token(user)
      {:ok, lv, _html} = live(conn, ~p"/users/reset-password/#{token}")

      {:ok, _lv, html} =
        lv
        |> form("#reset_password_form",
          user: %{password: "a brand new password", password_confirmation: "a brand new password"}
        )
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "Password reset successfully"
      assert Accounts.get_user_by_email_and_password(user.email, "a brand new password")
      refute Accounts.get_user_by_session_token(session)
      refute Accounts.get_user_by_reset_password_token(token)
    end

    test "shows errors and keeps the old password on bad input", %{
      conn: conn,
      user: user,
      token: token
    } do
      {:ok, lv, _html} = live(conn, ~p"/users/reset-password/#{token}")

      html =
        lv
        |> form("#reset_password_form",
          user: %{password: "short", password_confirmation: "short"}
        )
        |> render_submit()

      assert html =~ "should be at least 12 character(s)"
      assert Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end
  end
end
