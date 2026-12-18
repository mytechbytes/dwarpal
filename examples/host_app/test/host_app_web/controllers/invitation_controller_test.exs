defmodule HostAppWeb.InvitationControllerTest do
  use HostAppWeb.ConnCase, async: true

  import Ecto.Query

  alias Dwarpal.{Accounts, Invitations, Workspaces}
  alias Dwarpal.Invitations.Invitation

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme Traders", slug: "invite-co"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp invite(scope, email, roles \\ ["member"]) do
    {:ok, invitation} =
      Invitations.invite(scope, email, roles, fn token ->
        send(self(), {:token, token})
        "http://localhost/invitations/#{token}"
      end)

    assert_received {:token, token}
    {invitation, token}
  end

  describe "the invitation page" do
    test "says the link is wrong for an unknown token", %{conn: conn} do
      html = conn |> get(~p"/invitations/#{"nonsense"}") |> html_response(200)
      assert html =~ "Invitation not found"
      assert html =~ ~s(href="/users/log-in")
    end

    test "a visitor with no account sees a sign-up form for the invited address", %{
      conn: conn,
      scope: scope
    } do
      {_, token} = invite(scope, "newbie@example.com", ["admin"])

      html = conn |> get(~p"/invitations/#{token}") |> html_response(200)

      assert html =~ "Join Acme Traders"
      assert html =~ "newbie@example.com"
      assert html =~ "invitation_register_form"
      # The address cannot be changed on the form.
      refute html =~ ~s(name="user[email]")
    end

    test "a visitor who has an account is asked to log in, and returns here after", %{
      conn: conn,
      scope: scope
    } do
      user = confirmed_user_fixture()
      {_, token} = invite(scope, user.email)

      conn = get(conn, ~p"/invitations/#{token}")
      assert html_response(conn, 200) =~ "login_to_accept"
      assert get_session(conn, :user_return_to) == "/invitations/#{token}"

      # Logging in sends them back to the invitation.
      conn =
        conn
        |> recycle()
        |> post(~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/invitations/#{token}"
    end

    test "a signed-in user with the matching email can accept", %{
      conn: conn,
      scope: scope,
      workspace: workspace
    } do
      user = confirmed_user_fixture()
      {_, token} = invite(scope, user.email, ["viewer"])
      conn = log_in_user(conn, user)

      assert conn |> get(~p"/invitations/#{token}") |> html_response(200) =~ "accept_form"

      conn = post(conn, ~p"/invitations/#{token}/accept")
      assert redirected_to(conn) == "/w/invite-co"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Acme Traders"
      assert Workspaces.get_membership(user, workspace).roles == ["viewer"]
    end

    test "a user signed in as someone else is told so", %{conn: conn, scope: scope} do
      {_, token} = invite(scope, "invited@example.com")
      stranger = confirmed_user_fixture()

      html = conn |> log_in_user(stranger) |> get(~p"/invitations/#{token}") |> html_response(200)
      assert html =~ "wrong_account"
      assert html =~ "invited@example.com"
      refute html =~ "accept_form"
    end

    test "accepting as someone else is refused", %{conn: conn, scope: scope, workspace: workspace} do
      {_, token} = invite(scope, "invited@example.com")
      stranger = confirmed_user_fixture()

      conn = conn |> log_in_user(stranger) |> post(~p"/invitations/#{token}/accept")

      assert redirected_to(conn) == "/invitations/#{token}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "different email"
      refute Workspaces.get_membership(stranger, workspace)
    end

    test "an unverified user is asked to confirm first", %{conn: conn, scope: scope} do
      user = user_fixture(%{email: "unverified@example.com"})
      {_, token} = invite(scope, user.email)

      html = conn |> log_in_user(user) |> get(~p"/invitations/#{token}") |> html_response(200)
      assert html =~ "unverified"
      refute html =~ "accept_form"
    end

    test "a visitor cannot accept", %{conn: conn, scope: scope} do
      {_, token} = invite(scope, "someone@example.com")
      conn = post(conn, ~p"/invitations/#{token}/accept")
      assert redirected_to(conn) == "/invitations/#{token}"
    end

    test "expired, revoked and used invitations say so", %{conn: conn, scope: scope} do
      {expired, token1} = invite(scope, "a@example.com")

      HostApp.Repo.update_all(
        from(i in Invitation, where: i.id == ^expired.id),
        set: [expires_at: ~U[2020-01-01 00:00:00Z]]
      )

      {revoked, token2} = invite(scope, "b@example.com")
      {:ok, _} = Invitations.revoke(scope, revoked.id)

      person = confirmed_user_fixture()
      {_, token3} = invite(scope, person.email)
      {:ok, _} = Invitations.accept(person, token3)

      for {token, text} <- [
            {token1, "expired"},
            {token2, "cancelled"},
            {token3, "already been used"}
          ] do
        html = conn |> get(~p"/invitations/#{token}") |> html_response(200)
        assert html =~ "no longer open"
        assert html =~ text
        refute html =~ "accept_form"
      end
    end
  end

  describe "registering from the invitation" do
    test "creates a verified account, joins and signs in", %{
      conn: conn,
      scope: scope,
      workspace: workspace
    } do
      {_, token} = invite(scope, "newbie@example.com", ["manager"])

      conn =
        post(conn, ~p"/invitations/#{token}/register", %{
          "user" => %{"name" => "Newbie", "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/w/invite-co"
      assert get_session(conn, :user_token)

      user = Accounts.get_user_by_email("newbie@example.com")
      assert Accounts.confirmed?(user)
      assert Workspaces.get_membership(user, workspace).roles == ["manager"]

      # Signed in: the workspace dashboard opens.
      assert conn |> recycle() |> get("/w/invite-co") |> html_response(200) =~ "Acme Traders"
    end

    test "shows the errors for a weak password and keeps the invitation open", %{
      conn: conn,
      scope: scope
    } do
      {_, token} = invite(scope, "weak@example.com")

      html =
        conn
        |> post(~p"/invitations/#{token}/register", %{"user" => %{"password" => "short"}})
        |> html_response(200)

      assert html =~ "should be at least"
      refute Accounts.get_user_by_email("weak@example.com")
      assert {:ok, _} = Invitations.get_by_token(token)
    end

    test "an address with an account is sent to log in instead", %{conn: conn, scope: scope} do
      existing = confirmed_user_fixture()
      {_, token} = invite(scope, existing.email)

      conn =
        post(conn, ~p"/invitations/#{token}/register", %{
          "user" => %{"password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/invitations/#{token}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "already has an account"
      refute get_session(conn, :user_token)
    end

    test "an unknown token goes nowhere", %{conn: conn} do
      conn = post(conn, ~p"/invitations/#{"junk"}/register", %{"user" => %{"password" => "x"}})
      assert redirected_to(conn) == "/invitations/junk"
    end
  end
end
