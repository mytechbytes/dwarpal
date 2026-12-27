defmodule Dwarpal.SsoSessionTest do
  # async: false — sets the global encryption, sso, domains and two-factor config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, ApiTokens, Auth, Sso, Tenant, TwoFactor, Workspaces}
  alias Dwarpal.Workspaces.{Domain, Domains}

  setup do
    put_config(
      encryption_key: Base.encode64(:crypto.strong_rand_bytes(32)),
      sso: [enabled: true],
      domains: [enabled: true, dns: fn _ -> [] end],
      two_factor: [enabled: true, issuer: "Test"],
      api_tokens: [enabled: true],
      token_signing_secret: Base.encode64(:crypto.strong_rand_bytes(32))
    )

    owner = confirmed_user_fixture()
    acme = workspace_fixture(owner, %{slug: "acme-sso", name: "Acme"})

    domain =
      Tenant.system(fn ->
        TestRepo.insert!(%Domain{
          workspace_id: acme.id,
          domain: "acme.com",
          verification_token: "tok",
          verified_at: DateTime.utc_now() |> DateTime.truncate(:second)
        })
      end)

    person = confirmed_user_fixture(%{email: "pat@acme.com"})
    membership_fixture(acme, person, ["member"])

    %{acme: acme, person: person, scope: workspace_scope(owner, acme), domain: domain}
  end

  defp connect(scope, attrs) do
    {:ok, connection} =
      Sso.configure(
        scope,
        Enum.into(attrs, %{
          discovery_url: "https://idp.example.com",
          client_id: "id",
          secret: "sh!",
          enabled: true
        })
      )

    connection
  end

  defp session_user(user, workspace) do
    user
    |> Accounts.generate_user_session_token(sso_workspace_id: workspace.id)
    |> Accounts.get_user_by_session_token()
  end

  defp elsewhere(person) do
    other = workspace_fixture(confirmed_user_fixture(), %{slug: "other-sso"})
    membership_fixture(other, person, ["member"])
    other
  end

  test "an SSO session opens its own workspace only", %{
    scope: scope,
    acme: acme,
    person: person
  } do
    connect(scope, %{})
    other = elsewhere(person)
    user = session_user(person, acme)

    assert {:ok, _} = Workspaces.load_scope(user, acme.slug)
    assert Workspaces.load_scope(user, other.slug) == :error
    assert Workspaces.sso_restricted?(user, other.slug)
    refute Workspaces.sso_restricted?(user, "no-such-place")
    assert Workspaces.landing_path(%{user | last_workspace_id: other.id}) =~ acme.slug
  end

  test "with other workspaces it cannot add a way in or use the platform", %{
    scope: scope,
    acme: acme,
    person: person
  } do
    connect(scope, %{})
    elsewhere(person)
    user = session_user(person, acme)

    assert user.credential_lock == :sso
    assert {:error, changeset} = ApiTokens.create_personal_token(user, %{"name" => "x"})
    assert %{name: ["is not available in a single sign-on session"]} = errors_on(changeset)
    assert_raise Dwarpal.ForbiddenError, fn -> TwoFactor.begin_enrollment(user) end
    refute Dwarpal.platform_can?(Dwarpal.Scope.for_user(user), "platform_users:view")
  end

  test "someone with one workspace keeps their account settings", %{
    scope: scope,
    acme: acme,
    person: person
  } do
    connect(scope, %{})
    user = session_user(person, acme)

    assert user.sso_limited_to == acme.id
    refute user.credential_lock
    assert {:ok, _} = ApiTokens.create_personal_token(user, %{"name" => "x"})
  end

  test "enforced SSO reaches everything, having no other way in", %{
    scope: scope,
    acme: acme,
    person: person
  } do
    connect(scope, %{enforced: true})
    other = elsewhere(person)
    user = session_user(person, acme)

    refute user.sso_limited_to
    refute user.credential_lock
    assert {:ok, _} = Workspaces.load_scope(user, other.slug)
  end

  test "a connection that does not trust the provider asks for the code", %{
    scope: scope,
    acme: acme,
    person: person
  } do
    %{secret: secret} = TwoFactor.begin_enrollment(person)
    code = NimbleTOTP.verification_code(Base.decode32!(secret, padding: false))
    {:ok, _} = TwoFactor.confirm_enrollment(person, code)

    conn =
      Plug.Test.conn(:get, "/")
      |> Map.put(:secret_key_base, String.duplicate("k", 64))
      |> Plug.Test.init_test_session(%{dwarpal_sso_workspace: acme.id})

    connect(scope, %{})
    refute Sso.second_factor_required?(conn, person)

    connect(scope, %{trust_two_factor: false})
    assert Sso.second_factor_required?(conn, person)

    # The mark moves into the challenge, so another sign-in cannot pick it up.
    conn = Auth.start_two_factor(conn, person)
    refute Plug.Conn.get_session(conn, :dwarpal_sso_workspace)

    assert %{"sso_workspace_id" => id} = Plug.Conn.get_session(conn, :pending_two_factor)
    assert id == acme.id
  end

  test "a domain stops being verified after a week without its record", %{domain: domain} do
    assert Domains.recheck_verified() == 0
    assert %{failing_since: %DateTime{}, verified_at: %DateTime{}} = reload(domain)

    age(domain, 8)
    assert Domains.recheck_verified() == 1
    assert %{verified_at: nil, failing_since: nil} = reload(domain)
  end

  test "a record that comes back clears the failure", %{domain: domain} do
    Domains.recheck_verified()
    put_config(domains: [enabled: true, dns: fn _ -> ["dwarpal-verify=tok"] end])

    assert Domains.recheck_verified() == 0
    assert %{failing_since: nil, verified_at: %DateTime{}} = reload(domain)
  end

  defp reload(domain), do: Tenant.system(fn -> TestRepo.get!(Domain, domain.id) end)

  defp age(domain, days) do
    since = DateTime.utc_now() |> DateTime.add(-days, :day) |> DateTime.truncate(:second)

    Tenant.system(fn ->
      domain |> reload() |> Ecto.Changeset.change(failing_since: since) |> TestRepo.update!()
    end)
  end
end
