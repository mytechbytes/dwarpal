defmodule HostAppWeb.UserLive.SettingsTest do
  use HostAppWeb.ConnCase, async: true

  alias Dwarpal.Accounts

  # Opens the drawer that holds a section's form.
  defp open(lv, section), do: lv |> element("#edit_#{section}") |> render_click()

  describe "access" do
    test "redirects visitors to log in", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/users/log-in", flash: flash}}} =
               live(conn, ~p"/users/settings")

      assert flash["error"] =~ "must log in"
    end
  end

  describe "the page" do
    setup :register_and_log_in_user

    test "renders for a signed-in user", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/settings")
      assert html =~ "Account settings"
      refute html =~ "not confirmed yet"
    end

    test "tells an unverified user to confirm", %{conn: conn} do
      user = user_fixture()
      {:ok, _lv, html} = conn |> log_in_user(user) |> live(~p"/users/settings")
      assert html =~ "not confirmed yet"
    end
  end

  describe "account data (ID-16)" do
    setup :register_and_log_in_user

    test "offers an export link and a delete button", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings/data")
      assert has_element?(lv, "#export_data")
      assert has_element?(lv, "#delete_account")
      refute has_element?(lv, "#cancel_deletion")
    end

    test "shows a cancel option once deletion is scheduled", %{user: user} do
      {:ok, _user, _} = Accounts.request_account_deletion(user)
      {:ok, lv, _html} = build_conn() |> log_in_user(user) |> live(~p"/users/settings/data")

      assert has_element?(lv, "#deletion_scheduled")
      assert has_element?(lv, "#cancel_deletion")
      refute has_element?(lv, "#delete_account")
    end
  end

  describe "profile" do
    setup :register_and_log_in_user

    test "saves name, language and time zone", %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings")
      open(lv, "profile")
      own_time_zone(lv)

      html =
        lv
        |> form("#profile_form",
          user: %{name: "Asha Rao", locale: "hi-IN", time_zone: "Asia/Kolkata"}
        )
        |> render_submit()

      # The page switches to the chosen language at once.
      assert html =~ "प्रोफ़ाइल अपडेट हो गई।"
      updated = Accounts.get_user!(user.id)

      assert {updated.name, updated.locale, updated.time_zone} ==
               {"Asha Rao", "hi-IN", "Asia/Kolkata"}
    end

    test "goes back to the workspace time zone", %{conn: conn, user: user} do
      {:ok, user} = Accounts.update_user_profile(user, %{time_zone: "Asia/Kolkata"})
      {:ok, lv, _html} = live(conn, ~p"/users/settings")
      open(lv, "profile")

      lv
      |> form("#profile_form", user: %{use_workspace_time_zone: "true"})
      |> render_submit()

      assert Accounts.get_user!(user.id).time_zone == nil
    end

    test "shows errors for bad values", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings")
      open(lv, "profile")
      own_time_zone(lv)

      html =
        lv
        |> form("#profile_form", user: %{time_zone: "nowhere"})
        |> render_change()

      assert html =~ "must look like Area/City"

      html = lv |> form("#profile_form", user: %{time_zone: "nowhere"}) |> render_submit()
      assert html =~ "must look like Area/City"
    end
  end

  describe "email" do
    setup :register_and_log_in_user

    test "sends a confirmation link to the new address and a notice to the old", %{
      conn: conn,
      user: user
    } do
      {:ok, lv, _html} = live(conn, ~p"/users/settings")
      open(lv, "email")
      new_email = unique_user_email()

      html =
        lv
        |> form("#email_form", user: %{email: new_email}, current_password: valid_user_password())
        |> render_submit()

      assert html =~ "A link to confirm your email change has been sent"
      assert_received {:email, %{to: [{"", ^new_email}]}}
      old = user.email
      assert_received {:email, %{to: [{"", ^old}], subject: "Email change requested"}}
    end

    test "needs the right current password", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings")
      open(lv, "email")

      html =
        lv
        |> form("#email_form",
          user: %{email: unique_user_email()},
          current_password: "wrong password!!"
        )
        |> render_submit()

      assert html =~ "is not valid"
      refute_received {:email, _}
    end

    test "validates while typing", %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings")
      open(lv, "email")

      html =
        lv
        |> form("#email_form", user: %{email: user.email}, current_password: "x")
        |> render_change()

      assert html =~ "did not change"
    end

    test "the emailed link completes the change", %{conn: conn, user: user} do
      new_email = unique_user_email()

      {:ok, _} =
        Accounts.request_user_email_change(
          user,
          valid_user_password(),
          %{email: new_email},
          &"http://x/#{&1}"
        )

      assert_received {:email, %{to: [{"", ^new_email}], text_body: body}}
      [_, token] = Regex.run(~r{http://x/(\S+)}, body)

      conn = get(conn, ~p"/users/settings/confirm-email/#{token}")
      assert redirected_to(conn) == ~p"/users/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Email changed successfully"
      assert Accounts.get_user_by_email(new_email)
      refute Accounts.get_user_by_email(user.email)

      # The link works once.
      conn =
        get(
          build_conn() |> log_in_user(Accounts.get_user_by_email(new_email)),
          ~p"/users/settings/confirm-email/#{token}"
        )

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "invalid or it has expired"
    end

    test "a bad link is refused", %{conn: conn} do
      conn = get(conn, ~p"/users/settings/confirm-email/oops")
      assert redirected_to(conn) == ~p"/users/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "invalid or it has expired"
    end
  end

  describe "password" do
    setup :register_and_log_in_user

    test "validates while typing", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings/security")
      open(lv, "password")

      html =
        lv
        |> form("#password_form",
          current_password: valid_user_password(),
          user: %{password: "short", password_confirmation: "different"}
        )
        |> render_change()

      assert html =~ "should be at least 12 character(s)"
      assert html =~ "does not match password"
    end

    test "does not post an invalid password", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings/security")
      open(lv, "password")

      html =
        lv
        |> form("#password_form",
          current_password: valid_user_password(),
          user: %{password: "short", password_confirmation: "short"}
        )
        |> render_submit()

      assert html =~ "should be at least 12 character(s)"
    end

    test "changes the password, ends other sessions and signs in again", %{conn: conn, user: user} do
      other = Accounts.generate_user_session_token(user)
      {:ok, lv, _html} = live(conn, ~p"/users/settings/security")
      open(lv, "password")

      form =
        form(lv, "#password_form",
          current_password: valid_user_password(),
          user: %{password: "a brand new password", password_confirmation: "a brand new password"}
        )

      render_submit(form)
      new_conn = follow_trigger_action(form, conn)

      assert redirected_to(new_conn) == ~p"/users/settings"
      assert Phoenix.Flash.get(new_conn.assigns.flash, :info) =~ "Password updated successfully"
      assert get_session(new_conn, :user_token)
      refute Accounts.get_user_by_session_token(other)
      assert Accounts.get_user_by_email_and_password(user.email, "a brand new password")
    end

    test "a wrong current password changes nothing", %{conn: conn, user: user} do
      conn =
        post(conn, ~p"/users/settings/password", %{
          "current_password" => "wrong password!!",
          "user" => %{
            "password" => "a brand new password",
            "password_confirmation" => "a brand new password"
          }
        })

      assert redirected_to(conn) == ~p"/users/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "current_password is not valid"
      assert Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end
  end

  describe "log out links" do
    setup :register_and_log_in_user

    test "are shown", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings/security")
      assert has_element?(lv, "#log_out_everywhere")
      assert has_element?(lv, "#log_out_all")
    end
  end

  # The zone field shows once the workspace's zone is not wanted.
  defp own_time_zone(lv) do
    lv
    |> form("#profile_form", user: %{use_workspace_time_zone: "false"})
    |> render_change()
  end
end
