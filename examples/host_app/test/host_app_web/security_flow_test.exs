defmodule HostAppWeb.SecurityFlowTest do
  use HostAppWeb.ConnCase, async: true

  import Ecto.Query

  alias Dwarpal.Accounts
  alias Dwarpal.Audit.Event
  alias HostApp.Repo

  defp login(conn, email, password),
    do: post(conn, ~p"/users/log-in", %{"user" => %{"email" => email, "password" => password}})

  defp events(action, user),
    do: Repo.all(from e in Event, where: e.action == ^action and e.actor_id == ^user.id)

  describe "password sign-in" do
    test "a successful sign-in is recorded with the client address", %{conn: conn} do
      user = confirmed_user_fixture()
      conn = login(conn, user.email, valid_user_password())

      assert redirected_to(conn)
      assert [%{ip: ip}] = events("user.signed_in", user)
      assert ip == conn.remote_ip |> :inet.ntoa() |> to_string()
    end

    test "a failure is recorded and the message is the same as for an unknown email", %{
      conn: conn
    } do
      user = confirmed_user_fixture()

      wrong = login(conn, user.email, "not-the-password")
      assert redirected_to(wrong) == "/users/log-in"
      assert Phoenix.Flash.get(wrong.assigns.flash, :error) == "Invalid email or password"

      unknown = login(conn, "nobody@example.com", "not-the-password")
      assert Phoenix.Flash.get(unknown.assigns.flash, :error) == "Invalid email or password"

      assert [%{metadata: %{"reason" => "invalid_credentials"}}] =
               events("user.sign_in_failed", user)
    end

    test "repeated failures lock password sign-in and email the user", %{conn: conn} do
      user = confirmed_user_fixture()
      for _ <- 1..5, do: login(conn, user.email, "not-the-password")

      email = user.email
      assert_received {:email, %{to: [{"", ^email}], subject: "Password sign-in paused"}}
      assert Accounts.locked?(Accounts.get_user!(user.id))

      # The right password is refused, with the same message as any other failure.
      locked = login(conn, user.email, valid_user_password())
      assert redirected_to(locked) == "/users/log-in"
      assert Phoenix.Flash.get(locked.assigns.flash, :error) == "Invalid email or password"
      refute get_session(locked, :user_token)

      assert [_ | _] = events("user.locked", user)
    end

    test "a locked account can still sign in with an email link", %{conn: conn} do
      user = confirmed_user_fixture()
      for _ <- 1..5, do: login(conn, user.email, "not-the-password")
      assert Accounts.locked?(Accounts.get_user!(user.id))

      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))
      conn = post(conn, ~p"/users/log-in", %{"user" => %{"token" => token}})

      assert get_session(conn, :user_token)
    end

    test "too many attempts from one address are turned away", %{conn: conn} do
      for n <- 1..20 do
        login(conn, "ghost#{n}@example.com", "not-the-password")
      end

      limited = login(conn, "ghost21@example.com", "not-the-password")
      assert redirected_to(limited) == "/users/log-in"
      assert Phoenix.Flash.get(limited.assigns.flash, :error) =~ "Too many attempts. Try again in"

      # Even a real user's right password, from the same address.
      user = confirmed_user_fixture()
      held = login(conn, user.email, valid_user_password())
      assert Phoenix.Flash.get(held.assigns.flash, :error) =~ "Too many attempts"
      refute get_session(held, :user_token)

      # Another address is unaffected.
      other = %{conn | remote_ip: {172, 16, 0, 1}}
      assert get_session(login(other, user.email, valid_user_password()), :user_token)
    end
  end

  describe "emailed links" do
    test "the sign-in link request is limited per email", %{conn: conn} do
      user = confirmed_user_fixture()

      for _ <- 1..20 do
        {:ok, lv, _} = live(conn, ~p"/users/log-in")

        lv
        |> element("#login_form_magic")
        |> render_submit(%{"user" => %{"email" => user.email}})
      end

      {:ok, lv, _} = live(conn, ~p"/users/log-in")

      html =
        lv
        |> element("#login_form_magic")
        |> render_submit(%{"user" => %{"email" => user.email}})

      assert html =~ "Too many requests. Try again in"
    end

    test "the reset link request is limited per email", %{conn: conn} do
      user = confirmed_user_fixture()

      for _ <- 1..20 do
        {:ok, lv, _} = live(conn, ~p"/users/reset-password")
        lv |> form("#reset_password_form", user: %{email: user.email}) |> render_submit()
      end

      {:ok, lv, _} = live(conn, ~p"/users/reset-password")
      html = lv |> form("#reset_password_form", user: %{email: user.email}) |> render_submit()
      assert html =~ "Too many requests. Try again in"
    end
  end

  describe "other events" do
    test "a changed role and a switched app are recorded for the workspace", %{conn: conn} do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "audit-host"})
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["viewer"])

      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/audit-host/members")
      lv |> element("#member_actions_#{member.id} button", "Change roles") |> render_click()
      lv |> form("#roles_form", %{"roles" => ["manager"]}) |> render_submit()

      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/audit-host/apps")
      lv |> element("#app_reports button") |> render_click()

      scope = workspace_scope(owner, workspace)
      actions = scope |> Dwarpal.Audit.list() |> Enum.map(& &1.action)

      assert "member.roles_changed" in actions
      assert "app.enabled" in actions
    end
  end
end
