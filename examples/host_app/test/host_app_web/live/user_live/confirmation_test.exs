defmodule HostAppWeb.UserLive.ConfirmationTest do
  use HostAppWeb.ConnCase, async: true

  alias Dwarpal.Accounts

  describe "confirm with a link" do
    test "confirms the account on click", %{conn: conn} do
      user = user_fixture()
      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))

      {:ok, lv, html} = live(conn, ~p"/users/confirm/#{token}")
      assert html =~ "Confirm your account"

      {:ok, _lv, html} =
        lv
        |> element("#confirm_button")
        |> render_click()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "Your account was confirmed"
      assert Accounts.confirmed?(Accounts.get_user!(user.id))
    end

    test "an invalid link is turned away", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/confirm/bad-token")

      lv |> element("#confirm_button") |> render_click()
      flash = assert_redirect(lv, ~p"/")
      assert flash["error"] =~ "invalid or it has expired"
    end
  end

  describe "resend instructions" do
    test "sends a new link to an unconfirmed user", %{conn: conn} do
      user = user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/confirm")

      lv |> form("#resend_confirmation_form", user: %{email: user.email}) |> render_submit()
      flash = assert_redirect(lv, ~p"/")

      assert flash["info"] =~ "not yet confirmed"
      email = user.email
      assert_received {:email, %{to: [{"", ^email}]}}
    end

    test "sends nothing to a confirmed or unknown address, with the same message", %{conn: conn} do
      confirmed = confirmed_user_fixture()

      for email <- [confirmed.email, "nobody@example.com"] do
        {:ok, lv, _html} = live(conn, ~p"/users/confirm")

        lv |> form("#resend_confirmation_form", user: %{email: email}) |> render_submit()
        flash = assert_redirect(lv, ~p"/")

        assert flash["info"] =~ "not yet confirmed"
      end

      refute_received {:email, _}
    end
  end
end
