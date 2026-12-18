defmodule Dwarpal.SsoTest do
  # Not async: sets the global encryption_key and sso config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Sso, Tenant}
  alias Dwarpal.Workspaces.{Domain, SsoConnection}

  @discovery "https://idp.example.com"

  setup do
    put_config(
      encryption_key: Base.encode64(:crypto.strong_rand_bytes(32)),
      sso: [enabled: true]
    )

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "acme-co", name: "Acme"})
    verify_domain(workspace, "acme.com")

    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp verify_domain(workspace, domain) do
    Tenant.system(fn ->
      TestRepo.insert!(%Domain{
        workspace_id: workspace.id,
        domain: domain,
        verification_token: "tok-#{domain}",
        verified_at: DateTime.utc_now() |> DateTime.truncate(:second)
      })
    end)
  end

  defp configure!(scope, attrs) do
    {:ok, connection} =
      Sso.configure(
        scope,
        Enum.into(attrs, %{discovery_url: @discovery, client_id: "client-123", secret: "sh!"})
      )

    connection
  end

  defp session_conn do
    Plug.Test.conn(:get, "/") |> Plug.Test.init_test_session(%{})
  end

  describe "configure/2 and get/1" do
    test "stores the secret encrypted and reads it back", %{scope: scope} do
      connection = configure!(scope, enabled: true)

      assert connection.client_id == "client-123"
      assert connection.client_secret != "sh!"
      assert SsoConnection.client_secret(connection) == "sh!"
      assert Sso.get(scope).discovery_url == @discovery
    end

    test "keeps the stored secret when none is given on update", %{scope: scope} do
      configure!(scope, enabled: false)
      {:ok, updated} = Sso.configure(scope, %{discovery_url: @discovery, client_id: "new-id"})

      assert updated.client_id == "new-id"
      assert SsoConnection.client_secret(updated) == "sh!"
    end

    test "refuses without an encryption key", %{scope: scope} do
      put_config(encryption_key: nil)

      assert Sso.configure(scope, %{discovery_url: @discovery, client_id: "x", secret: "y"}) ==
               {:error, :no_encryption}
    end

    test "needs settings:edit", %{workspace: workspace} do
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["member"])

      assert Sso.configure(workspace_scope(member, workspace), %{
               discovery_url: @discovery,
               client_id: "x"
             }) == {:error, :forbidden}
    end
  end

  describe "for_email/1 and enforced_for?/1" do
    test "match a verified domain only when enabled", %{scope: scope} do
      configure!(scope, enabled: false)
      assert Sso.for_email("alice@acme.com") == :none

      configure!(scope, enabled: true)
      assert {:ok, %SsoConnection{}} = Sso.for_email("alice@acme.com")
      assert Sso.for_email("alice@other.com") == :none
    end

    test "enforced_for? follows the enforced flag", %{scope: scope} do
      configure!(scope, enabled: true, enforced: false)
      refute Sso.enforced_for?("alice@acme.com")

      configure!(scope, enabled: true, enforced: true)
      assert Sso.enforced_for?("alice@acme.com")
      refute Sso.enforced_for?("alice@other.com")
    end
  end

  describe "enforced SSO blocks other sign-in methods" do
    setup %{scope: scope} do
      configure!(scope, enabled: true, enforced: true)
      %{user: confirmed_user_fixture(%{email: "alice@acme.com"})}
    end

    test "password sign-in is refused" do
      assert {:error, :sso_required} =
               Accounts.authenticate("alice@acme.com", valid_user_password())
    end

    test "a magic link is refused", %{user: user} do
      {encoded, token} =
        Dwarpal.Accounts.UserToken.build_email_token(user, "magic_link", user.email)

      TestRepo.insert!(token)
      assert {:error, :not_found} = Accounts.login_user_by_magic_link(encoded)
    end
  end

  describe "authorize/3 and callback/3" do
    setup %{scope: scope} do
      configure!(scope, enabled: true)
      :ok
    end

    test "walks the OIDC flow and signs a new user in", %{} do
      put_config(
        sso: [
          enabled: true,
          authorize_fun: fn _config ->
            {:ok, %{url: "https://idp.example.com/auth", session_params: %{"n" => "1"}}}
          end,
          callback_fun: fn _config, _params ->
            {:ok, %{user: %{"sub" => "s1", "email" => "bob@acme.com", "name" => "Bob"}}}
          end
        ]
      )

      {:ok, conn, url} = Sso.authorize(session_conn(), "bob@acme.com", "https://app/cb")
      assert url == "https://idp.example.com/auth"

      assert {:ok, _conn, user, :created} = Sso.callback(conn, %{"code" => "c"}, "https://app/cb")
      assert user.email == "bob@acme.com"
      assert Accounts.confirmed?(user)
    end

    test "rejects an email outside the workspace's verified domains", %{} do
      put_config(
        sso: [
          enabled: true,
          authorize_fun: fn _config -> {:ok, %{url: "https://idp/auth", session_params: %{}}} end,
          callback_fun: fn _config, _params ->
            {:ok, %{user: %{"sub" => "s2", "email" => "eve@evil.com"}}}
          end
        ]
      )

      {:ok, conn, _url} = Sso.authorize(session_conn(), "bob@acme.com", "https://app/cb")
      assert {:error, _conn, :domain_mismatch} = Sso.callback(conn, %{}, "https://app/cb")
    end

    test "authorize for a non-SSO email is :no_sso" do
      assert {:error, :no_sso} =
               Sso.authorize(session_conn(), "nobody@other.com", "https://app/cb")
    end

    test "authorize surfaces a provider error" do
      put_config(sso: [enabled: true, authorize_fun: fn _ -> {:error, :boom} end])

      assert {:error, :provider_error} =
               Sso.authorize(session_conn(), "bob@acme.com", "https://app/cb")
    end

    test "callback without stashed state is rejected" do
      assert {:error, _conn, :invalid_session} =
               Sso.callback(session_conn(), %{}, "https://app/cb")
    end

    test "callback surfaces a provider error" do
      put_config(
        sso: [
          enabled: true,
          authorize_fun: fn _ -> {:ok, %{url: "https://idp/auth", session_params: %{}}} end,
          callback_fun: fn _, _ -> {:error, :bad_token} end
        ]
      )

      {:ok, conn, _} = Sso.authorize(session_conn(), "bob@acme.com", "https://app/cb")
      assert {:error, _conn, :bad_token} = Sso.callback(conn, %{}, "https://app/cb")
    end

    test "callback with an existing user signs in without creating one" do
      existing = confirmed_user_fixture(%{email: "dana@acme.com"})

      put_config(
        sso: [
          enabled: true,
          authorize_fun: fn _ -> {:ok, %{url: "https://idp/auth", session_params: %{}}} end,
          callback_fun: fn _, _ -> {:ok, %{user: %{"email" => "dana@acme.com"}}} end
        ]
      )

      {:ok, conn, _} = Sso.authorize(session_conn(), "dana@acme.com", "https://app/cb")
      assert {:ok, _conn, user, :existing} = Sso.callback(conn, %{}, "https://app/cb")
      assert user.id == existing.id
    end
  end

  describe "verified_domains/1 and delete/1" do
    setup %{scope: scope} do
      configure!(scope, enabled: true)
      :ok
    end

    test "verified_domains lists the workspace's verified domains", %{scope: scope} do
      assert Sso.verified_domains(scope) == ["acme.com"]
    end

    test "delete removes the connection", %{scope: scope} do
      assert %SsoConnection{} = Sso.get(scope)
      assert :ok = Sso.delete(scope)
      assert Sso.get(scope) == nil
    end

    test "delete needs settings:edit", %{workspace: workspace} do
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["member"])
      assert Sso.delete(workspace_scope(member, workspace)) == {:error, :forbidden}
    end
  end
end
