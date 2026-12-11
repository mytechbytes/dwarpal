defmodule Dwarpal.OAuthTest do
  use Dwarpal.DataCase, async: true

  # Failed provider calls are logged; keep the test output clean.
  @moduletag :capture_log

  import Dwarpal.TestHelpers
  import Plug.Conn

  alias Dwarpal.{Accounts, Auth, Identities, OAuth, Scope}

  @redirect "https://app.test/auth/google/callback"
  @callback_params %{"state" => "fake-state", "code" => "abc"}

  defp new_conn do
    :get
    |> Plug.Test.conn("/")
    |> Map.put(:secret_key_base, String.duplicate("s", 64))
    |> Plug.Test.init_test_session(%{})
    |> Phoenix.Controller.fetch_flash([])
  end

  defp started(provider \\ "google", opts \\ [], conn \\ new_conn()) do
    {:ok, conn, _url} = OAuth.authorize(conn, provider, @redirect, opts)
    conn
  end

  describe "enabled_providers/0, enabled?/1 and parse_provider/1" do
    test "lists the providers that are switched on" do
      assert OAuth.enabled_providers() == [:google, :microsoft]
      assert OAuth.enabled?(:google)
      refute OAuth.enabled?(:github)
    end

    test "parse_provider/1 accepts only enabled providers" do
      assert {:ok, :google} = OAuth.parse_provider("google")
      assert {:ok, :microsoft} = OAuth.parse_provider(:microsoft)
      assert :error = OAuth.parse_provider("github")
      assert :error = OAuth.parse_provider("GOOGLE")
      assert :error = OAuth.parse_provider(nil)
      assert :error = OAuth.parse_provider(123)
    end
  end

  describe "authorize/4" do
    test "returns the provider URL and keeps the session params for the callback" do
      assert {:ok, conn, url} = OAuth.authorize(new_conn(), "google", @redirect)

      assert url =~ "https://provider.test/authorize?"
      assert url =~ "client_id=test-google-id"
      assert url =~ URI.encode_www_form(@redirect)

      assert %{provider: :google, intent: :sign_in, session_params: %{state: "fake-state"}} =
               get_session(conn, :dwarpal_oauth)
    end

    test "remembers the link intent" do
      conn = started("google", intent: :link)
      assert %{intent: :link} = get_session(conn, :dwarpal_oauth)
    end

    test "refuses an unknown provider" do
      assert {:error, :provider_disabled} = OAuth.authorize(new_conn(), "github", @redirect)
    end
  end

  describe "callback/4 signing in" do
    test "creates a verified user for a new Google account" do
      claims = oauth_claims()
      stub_oauth_user(claims)

      assert {_conn, {:signed_in, user, :created}} =
               OAuth.callback(started(), "google", @callback_params, @redirect)

      assert user.email == claims["email"]
      assert Accounts.confirmed?(user)
    end

    test "the session params are used up by one callback" do
      stub_oauth_user(oauth_claims())

      {conn, {:signed_in, _, _}} =
        OAuth.callback(started(), "google", @callback_params, @redirect)

      refute get_session(conn, :dwarpal_oauth)

      assert {_conn, {:error, :invalid_session}} =
               OAuth.callback(conn, "google", @callback_params, @redirect)
    end

    test "Microsoft's email is never treated as verified" do
      claims = oauth_claims(email_verified: true)
      stub_oauth_user(claims)

      {_conn, {:signed_in, user, :created}} =
        OAuth.callback(started("microsoft"), "microsoft", @callback_params, @redirect)

      refute Accounts.confirmed?(user)
      assert [%{email_verified: false}] = Identities.list_identities(user)
    end

    test "signs in an existing identity" do
      claims = oauth_claims()
      stub_oauth_user(claims)

      {_, {:signed_in, user, :created}} =
        OAuth.callback(started(), "google", @callback_params, @redirect)

      assert {_, {:signed_in, same, :existing}} =
               OAuth.callback(started(), "google", @callback_params, @redirect)

      assert same.id == user.id
    end

    test "links automatically to a verified account with the same email" do
      user = confirmed_user_fixture()
      stub_oauth_user(oauth_claims(email: user.email))

      assert {_, {:signed_in, found, :linked}} =
               OAuth.callback(started(), "google", @callback_params, @redirect)

      assert found.id == user.id
    end

    test "asks the user to sign in first when the match is not trusted, and holds the identity" do
      user = confirmed_user_fixture()
      stub_oauth_user(oauth_claims(email: user.email))

      {conn, {:needs_link, email}} =
        OAuth.callback(started("microsoft"), "microsoft", @callback_params, @redirect)

      assert email == user.email
      assert Identities.list_identities(user) == []
      assert %{provider: "microsoft", email: ^email} = OAuth.pending_identity(conn)
    end

    test "a provider without an email cannot sign in" do
      stub_oauth_user(%{"sub" => "no-email"})

      assert {_, {:error, :no_email}} =
               OAuth.callback(started(), "google", @callback_params, @redirect)
    end

    test "an unusable email is reported as an invalid user" do
      stub_oauth_user(oauth_claims(email: "not an email"))

      assert {_, {:error, :invalid_user}} =
               OAuth.callback(started(), "google", @callback_params, @redirect)
    end
  end

  describe "callback/4 failures" do
    test "a provider error is reported without details" do
      stub_oauth_user({:error, :access_denied})

      assert {_, {:error, :provider_error}} =
               OAuth.callback(started(), "google", @callback_params, @redirect)
    end

    test "a wrong state is rejected" do
      stub_oauth_user(oauth_claims())

      assert {_, {:error, :provider_error}} =
               OAuth.callback(started(), "google", %{"state" => "forged"}, @redirect)
    end

    test "claims without a subject are rejected" do
      stub_oauth_user(%{"email" => "a@b.com"})

      assert {_, {:error, :provider_error}} =
               OAuth.callback(started(), "google", @callback_params, @redirect)

      stub_oauth_user(%{"sub" => "", "email" => "a@b.com"})

      assert {_, {:error, :provider_error}} =
               OAuth.callback(started(), "google", @callback_params, @redirect)
    end

    test "a callback without a started flow is rejected" do
      stub_oauth_user(oauth_claims())

      assert {_, {:error, :invalid_session}} =
               OAuth.callback(new_conn(), "google", @callback_params, @redirect)
    end

    test "a callback for another provider than the one started is rejected" do
      stub_oauth_user(oauth_claims())

      assert {_, {:error, :invalid_session}} =
               OAuth.callback(started("google"), "microsoft", @callback_params, @redirect)
    end

    test "an unknown provider is rejected" do
      assert {_, {:error, :provider_disabled}} =
               OAuth.callback(new_conn(), "github", %{}, @redirect)
    end
  end

  describe "callback/4 linking a provider to the signed-in user" do
    setup do
      user = confirmed_user_fixture()
      conn = new_conn() |> assign(:current_scope, Scope.for_user(user))
      %{user: user, conn: conn}
    end

    test "adds the provider", %{user: user, conn: conn} do
      stub_oauth_user(oauth_claims(email: "other@example.com"))

      assert {_, {:linked, :google}} =
               OAuth.callback(
                 started("google", [intent: :link], conn),
                 "google",
                 @callback_params,
                 @redirect
               )

      assert [%{provider: "google"}] = Identities.list_identities(user)
    end

    test "needs someone signed in" do
      stub_oauth_user(oauth_claims())

      assert {_, {:error, :not_signed_in}} =
               OAuth.callback(
                 started("google", intent: :link),
                 "google",
                 @callback_params,
                 @redirect
               )
    end

    test "an identity that belongs to someone else is refused", %{conn: conn} do
      claims = oauth_claims()
      stub_oauth_user(claims)

      {_, {:signed_in, _, :created}} =
        OAuth.callback(started(), "google", @callback_params, @redirect)

      assert {_, {:error, :identity_taken}} =
               OAuth.callback(
                 started("google", [intent: :link], conn),
                 "google",
                 @callback_params,
                 @redirect
               )
    end

    test "a second identity for the same provider is refused", %{user: user, conn: conn} do
      {:ok, _} = Identities.link_identity(user, :google, %{uid: "first"})
      stub_oauth_user(oauth_claims())

      assert {_, {:error, :already_linked}} =
               OAuth.callback(
                 started("google", [intent: :link], conn),
                 "google",
                 @callback_params,
                 @redirect
               )
    end

    test "an identity that cannot be saved is reported", %{conn: conn} do
      stub_oauth_user(oauth_claims(sub: String.duplicate("x", 300)))

      assert {_, {:error, :invalid_user}} =
               OAuth.callback(
                 started("google", [intent: :link], conn),
                 "google",
                 @callback_params,
                 @redirect
               )
    end
  end

  describe "linking after signing in to the matching account" do
    test "Auth.create_session links the held identity" do
      user = confirmed_user_fixture()
      stub_oauth_user(oauth_claims(email: user.email))

      {conn, {:needs_link, _}} =
        OAuth.callback(started("microsoft"), "microsoft", @callback_params, @redirect)

      conn = Auth.create_session(conn, user)

      assert [%{provider: "microsoft"}] = Identities.list_identities(user)
      refute get_session(conn, :dwarpal_pending_identity)
    end

    test "signing in as another account does not link it" do
      user = confirmed_user_fixture()
      other = confirmed_user_fixture()
      stub_oauth_user(oauth_claims(email: user.email))

      {conn, {:needs_link, _}} =
        OAuth.callback(started("microsoft"), "microsoft", @callback_params, @redirect)

      Auth.create_session(conn, other)

      assert Identities.list_identities(user) == []
      assert Identities.list_identities(other) == []
    end

    test "an ordinary sign-in is unaffected" do
      user = confirmed_user_fixture()
      conn = Auth.create_session(new_conn(), user)
      assert get_session(conn, :user_token)
      assert Identities.list_identities(user) == []
    end
  end

  describe "normalize/2" do
    test "trims the email and drops an empty one" do
      assert {:ok, %{email: "a@b.com"}} =
               OAuth.normalize(:google, %{"sub" => "1", "email" => "  a@b.com "})

      assert {:ok, %{email: nil}} = OAuth.normalize(:google, %{"sub" => "1", "email" => "   "})
      assert {:ok, %{email: nil}} = OAuth.normalize(:google, %{"sub" => "1", "email" => 5})
    end

    test "Google's email_verified must be exactly true" do
      for value <- ["true", 1, nil, false] do
        assert {:ok, %{email_verified: false}} =
                 OAuth.normalize(:google, %{
                   "sub" => "1",
                   "email" => "a@b.com",
                   "email_verified" => value
                 })
      end

      assert {:ok, %{email_verified: true}} =
               OAuth.normalize(:google, %{
                 "sub" => "1",
                 "email" => "a@b.com",
                 "email_verified" => true
               })
    end

    test "an email that is not there is never verified" do
      assert {:ok, %{email_verified: false}} =
               OAuth.normalize(:google, %{"sub" => "1", "email_verified" => true})
    end
  end
end
