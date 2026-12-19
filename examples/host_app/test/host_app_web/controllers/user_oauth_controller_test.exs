defmodule HostAppWeb.UserOAuthControllerTest do
  use HostAppWeb.ConnCase, async: true

  # Failed provider calls are logged; keep the test output clean.
  @moduletag :capture_log

  alias Dwarpal.{Accounts, Identities}

  @google_callback "/auth/google/callback?state=fake-state&code=abc"

  defp start(conn, provider \\ "google", query \\ "") do
    conn = get(conn, "/auth/#{provider}#{query}")
    assert redirected_to(conn) =~ "https://provider.test/authorize"
    conn
  end

  defp enroll_two_factor(user) do
    %{secret: secret} = Dwarpal.TwoFactor.begin_enrollment(user)
    code = NimbleTOTP.verification_code(Base.decode32!(secret, padding: false))
    {:ok, _codes} = Dwarpal.TwoFactor.confirm_enrollment(user, code)
  end

  describe "GET /auth/:provider" do
    test "sends the browser to the provider", %{conn: conn} do
      conn = get(conn, ~p"/auth/google")
      url = redirected_to(conn)

      assert url =~ "client_id=test-google-id"
      assert url =~ URI.encode_www_form(HostAppWeb.Endpoint.url() <> "/auth/google/callback")
    end

    test "an unknown provider is turned away", %{conn: conn} do
      conn = get(conn, ~p"/auth/github")
      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "not available"
    end

    test "linking needs a signed-in user", %{conn: conn} do
      conn = get(conn, ~p"/auth/google?intent=link")
      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Log in first"
    end
  end

  describe "sign in" do
    test "a new Google user is created, verified and signed in", %{conn: conn} do
      claims = oauth_claims()
      stub_oauth_user(claims)

      conn = conn |> start() |> get(@google_callback)

      assert redirected_to(conn) == ~p"/"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Welcome"
      assert get_session(conn, :user_token)

      user = Accounts.get_user_by_email(claims["email"])
      assert Accounts.confirmed?(user)
      assert [%{provider: "google"}] = Identities.list_identities(user)
      refute_received {:email, _}

      # A signed-in user with no workspace is sent on to the picker.
      conn = get(conn, ~p"/")
      assert redirected_to(conn) == ~p"/workspaces"
      assert conn |> recycle() |> get(~p"/workspaces") |> html_response(200) =~ claims["email"]
    end

    test "signing in again uses the same account", %{conn: conn} do
      claims = oauth_claims()
      stub_oauth_user(claims)
      first = conn |> start() |> get(@google_callback)
      second = build_conn() |> start() |> get(@google_callback)

      assert redirected_to(second) == ~p"/"
      assert Phoenix.Flash.get(second.assigns.flash, :info) =~ "Welcome back"
      assert Accounts.get_user_by_email(claims["email"])
      assert get_session(first, :user_token) != get_session(second, :user_token)
    end

    test "a new Microsoft user is signed in but must confirm their email", %{conn: conn} do
      claims = oauth_claims()
      stub_oauth_user(claims)

      conn = conn |> start("microsoft") |> get("/auth/microsoft/callback?state=fake-state")

      assert redirected_to(conn) == ~p"/"
      user = Accounts.get_user_by_email(claims["email"])
      refute Accounts.confirmed?(user)

      email = user.email
      assert_received {:email, %{to: [{"", ^email}], subject: "Confirm your email address"}}
    end

    test "a verified Google email links to a verified account", %{conn: conn} do
      user = confirmed_user_fixture()
      stub_oauth_user(oauth_claims(email: user.email))

      conn = conn |> start() |> get(@google_callback)

      assert redirected_to(conn) == ~p"/"
      assert [%{provider: "google"}] = Identities.list_identities(user)
    end

    test "an account with two-factor is asked for a code first", %{conn: conn} do
      user = confirmed_user_fixture()
      enroll_two_factor(user)
      stub_oauth_user(oauth_claims(email: user.email))

      conn = conn |> start() |> get(@google_callback)

      assert redirected_to(conn) == ~p"/users/two-factor"
      refute get_session(conn, :user_token)
    end

    test "an untrusted match asks the user to log in, then links", %{conn: conn} do
      user = confirmed_user_fixture()
      stub_oauth_user(oauth_claims(email: user.email))

      conn = conn |> start("microsoft") |> get("/auth/microsoft/callback?state=fake-state")

      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "already exists"
      refute get_session(conn, :user_token)
      assert Identities.list_identities(user) == []

      # Logging in to that account links the Microsoft identity.
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == ~p"/"
      assert [%{provider: "microsoft"}] = Identities.list_identities(user)
    end

    test "logging in as someone else does not link", %{conn: conn} do
      user = confirmed_user_fixture()
      other = confirmed_user_fixture()
      stub_oauth_user(oauth_claims(email: user.email))

      conn = conn |> start("microsoft") |> get("/auth/microsoft/callback?state=fake-state")

      post(conn, ~p"/users/log-in", %{
        "user" => %{"email" => other.email, "password" => valid_user_password()}
      })

      assert Identities.list_identities(user) == []
      assert Identities.list_identities(other) == []
    end

    test "a provider error is reported", %{conn: conn} do
      stub_oauth_user({:error, :access_denied})
      conn = conn |> start() |> get(@google_callback)

      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "could not sign you in"
      refute get_session(conn, :user_token)
    end

    test "a callback that was never started is rejected", %{conn: conn} do
      stub_oauth_user(oauth_claims())
      conn = get(conn, @google_callback)

      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "took too long"
    end

    test "a provider that shares no email is reported", %{conn: conn} do
      stub_oauth_user(%{"sub" => "no-email"})
      conn = conn |> start() |> get(@google_callback)

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "did not share an email"
    end
  end

  describe "link and unlink from settings" do
    setup :register_and_log_in_user

    test "links the provider to the signed-in user", %{conn: conn, user: user} do
      stub_oauth_user(oauth_claims(email: "somewhere-else@example.com"))

      conn = conn |> start("google", "?intent=link") |> get(@google_callback)

      assert redirected_to(conn) == ~p"/users/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Google account linked"
      assert [%{provider: "google"}] = Identities.list_identities(user)
    end

    test "an account that belongs to someone else is refused", %{conn: conn, user: user} do
      claims = oauth_claims()
      stub_oauth_user(claims)
      build_conn() |> start() |> get(@google_callback)

      conn = conn |> start("google", "?intent=link") |> get(@google_callback)

      assert redirected_to(conn) == ~p"/users/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "already linked to another user"
      assert Identities.list_identities(user) == []
    end

    test "the settings page lists the providers and unlinks one", %{conn: conn, user: user} do
      {:ok, _} = Identities.link_identity(user, :google, %{uid: "g-1", email: nil})

      {:ok, lv, html} = live(conn, ~p"/users/settings/security")
      assert html =~ "Sign-in methods"
      assert has_element?(lv, "#unlink_google")
      assert has_element?(lv, "#link_microsoft")

      html = lv |> element("#unlink_google") |> render_click()
      assert html =~ "Google account unlinked."
      assert Identities.list_identities(user) == []
      assert has_element?(lv, "#link_google")
    end

    test "unlinking something that is not linked is reported", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings")
      html = render_click(lv, "unlink", %{"provider" => "google"})
      assert html =~ "That account is not linked."
    end

    test "an unknown provider cannot be unlinked", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings")

      assert render_click(lv, "unlink", %{"provider" => "github"}) =~
               "That account is not linked."
    end
  end

  describe "the screens" do
    test "login and registration offer the enabled providers", %{conn: conn} do
      for path <- [~p"/users/log-in", ~p"/users/register"] do
        {:ok, lv, _html} = live(conn, path)
        assert has_element?(lv, "#sign_in_with_google")
        assert has_element?(lv, "#sign_in_with_microsoft")
      end
    end
  end

  describe "confirming a provider-created account" do
    test "keeps the identity when the user is signed in as that account", %{conn: conn} do
      claims = oauth_claims()
      stub_oauth_user(claims)
      conn = conn |> start("microsoft") |> get("/auth/microsoft/callback?state=fake-state")
      user = Accounts.get_user_by_email(claims["email"])

      assert_received {:email, %{text_body: body}}
      [_, token] = Regex.run(~r{/users/confirm/(\S+)}, body)

      {:ok, lv, _html} = live(conn, ~p"/users/confirm/#{token}")
      lv |> element("#confirm_button") |> render_click()

      assert Accounts.confirmed?(Accounts.get_user!(user.id))
      assert [%{provider: "microsoft"}] = Identities.list_identities(user)
    end

    test "drops the identity when someone else confirms the email", %{conn: conn} do
      claims = oauth_claims()
      stub_oauth_user(claims)
      conn |> start("microsoft") |> get("/auth/microsoft/callback?state=fake-state")
      user = Accounts.get_user_by_email(claims["email"])

      assert_received {:email, %{text_body: body}}
      [_, token] = Regex.run(~r{/users/confirm/(\S+)}, body)

      # The real mailbox owner opens the link in another browser.
      {:ok, lv, _html} = live(build_conn(), ~p"/users/confirm/#{token}")
      lv |> element("#confirm_button") |> render_click()

      assert Accounts.confirmed?(Accounts.get_user!(user.id))
      assert Identities.list_identities(user) == []
    end
  end
end
