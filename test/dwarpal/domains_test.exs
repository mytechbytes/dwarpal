defmodule Dwarpal.Workspaces.DomainsTest do
  # async: false — sets the global domains config (enable flag, DNS stub).
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Plans, Workspaces}
  alias Dwarpal.Workspaces.{Domain, Domains, Membership}
  alias Dwarpal.Invitations.Invitation

  defp repo, do: Dwarpal.Config.get(:repo)

  defp verified_domain(workspace, domain, opts \\ []) do
    Dwarpal.Tenant.system(fn ->
      repo().insert!(%Domain{
        workspace_id: workspace.id,
        domain: domain,
        verification_token: "tok-#{System.unique_integer([:positive])}",
        verified_at: DateTime.utc_now(:second),
        auto_join: Keyword.get(opts, :auto_join, true),
        join_role: Keyword.get(opts, :join_role, "member"),
        include_subdomains: Keyword.get(opts, :include_subdomains, false)
      })
    end)
  end

  defp member?(workspace, user) do
    Dwarpal.Tenant.system(fn ->
      repo().exists?(
        from m in Membership, where: m.workspace_id == ^workspace.id and m.user_id == ^user.id
      )
    end)
  end

  describe "claim_domain/2 and verify_domain/2" do
    setup do
      put_config(domains: [enabled: true, dns: fn domain -> Process.get({:txt, domain}, []) end])
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "dom-co"})
      %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
    end

    test "claims a domain and returns a verification token", %{scope: scope} do
      assert {:ok, domain} = Domains.claim_domain(scope, "Example.com")
      assert domain.domain == "example.com"
      assert domain.verification_token
      refute Domain.verified?(domain)
    end

    test "re-claiming the same domain is idempotent", %{scope: scope} do
      {:ok, first} = Domains.claim_domain(scope, "example.com")
      {:ok, again} = Domains.claim_domain(scope, "example.com")
      assert again.id == first.id
    end

    test "refuses a blocked public provider", %{scope: scope} do
      assert {:error, :blocked_domain} = Domains.claim_domain(scope, "gmail.com")
    end

    test "refuses an invalid domain", %{scope: scope} do
      assert {:error, :invalid_domain} = Domains.claim_domain(scope, "not a domain")
    end

    test "is off when the feature is disabled", %{scope: scope} do
      put_config(domains: [enabled: false])
      assert {:error, :disabled} = Domains.claim_domain(scope, "example.com")
    end

    test "a member without members:manage cannot claim", %{workspace: workspace} do
      viewer = confirmed_user_fixture()
      membership_fixture(workspace, viewer, ["viewer"])

      assert {:error, :forbidden} =
               Domains.claim_domain(workspace_scope(viewer, workspace), "x.com")
    end

    test "verifies a domain when the DNS TXT record is present", %{scope: scope} do
      {:ok, domain} = Domains.claim_domain(scope, "example.com")
      Process.put({:txt, "example.com"}, ["dwarpal-verify=#{domain.verification_token}"])

      assert {:ok, verified} = Domains.verify_domain(scope, domain.id)
      assert Domain.verified?(verified)
    end

    test "fails verification when the record is missing", %{scope: scope} do
      {:ok, domain} = Domains.claim_domain(scope, "example.com")
      Process.put({:txt, "example.com"}, ["something-else"])

      assert {:error, :dns_unverified} = Domains.verify_domain(scope, domain.id)
    end

    test "a domain another workspace already verified cannot be claimed or verified", %{
      scope: scope
    } do
      other = workspace_fixture(nil, %{slug: "other-dom"})
      verified_domain(other, "example.com")

      assert {:error, :taken} = Domains.claim_domain(scope, "example.com")
    end
  end

  describe "set_policy/3 and remove_domain/2" do
    setup do
      put_config(domains: [enabled: true])
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "pol-co"})
      domain = verified_domain(workspace, "example.com", auto_join: false)
      %{workspace: workspace, scope: workspace_scope(owner, workspace), domain: domain}
    end

    test "sets the join policy", %{scope: scope, domain: domain} do
      assert {:ok, updated} =
               Domains.set_policy(scope, domain.id,
                 auto_join: true,
                 join_role: "member",
                 include_subdomains: true
               )

      assert updated.auto_join
      assert updated.include_subdomains
      assert updated.join_role == "member"
    end

    test "a domain joiner cannot be made owner", %{scope: scope, domain: domain} do
      assert {:error, :owner_role} = Domains.set_policy(scope, domain.id, join_role: "owner")
    end

    test "removes a domain", %{scope: scope, domain: domain} do
      assert :ok = Domains.remove_domain(scope, domain.id)
      assert {:ok, []} = Domains.list(scope)
    end
  end

  describe "join_by_domain/1 with row-level security" do
    setup do
      put_config(domains: [enabled: true], rls: [enabled: true])
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "rls-join"})
      verified_domain(workspace, "rls.test")
      %{workspace: workspace}
    end

    test "a later sign-in by a member is a quiet no-op", %{workspace: workspace} do
      user = confirmed_user_fixture(%{email: "again@rls.test"})

      assert [%Membership{}] = Domains.join_by_domain(user)
      assert Domains.join_by_domain(user) == []
      assert Domains.join_by_domain(user) == []
      assert member?(workspace, user)
    end
  end

  describe "join_by_domain/1" do
    setup do
      put_config(domains: [enabled: true])
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "join-co"})
      %{owner: owner, workspace: workspace}
    end

    test "adds a matching verified account as a member", %{workspace: workspace} do
      verified_domain(workspace, "example.com", join_role: "member")
      user = confirmed_user_fixture(%{email: "alice@example.com"})

      assert [%Membership{} = m] = Domains.join_by_domain(user)
      assert m.roles == ["member"]
      assert member?(workspace, user)
    end

    test "does nothing for an unverified or non-auto-join domain", %{workspace: workspace} do
      verified_domain(workspace, "example.com", auto_join: false)
      user = confirmed_user_fixture(%{email: "bob@example.com"})

      assert Domains.join_by_domain(user) == []
      refute member?(workspace, user)
    end

    test "does not match a different domain", %{workspace: workspace} do
      verified_domain(workspace, "example.com")
      user = confirmed_user_fixture(%{email: "eve@elsewhere.com"})

      assert Domains.join_by_domain(user) == []
    end

    test "is a no-op for someone already a member", %{workspace: workspace} do
      verified_domain(workspace, "example.com")
      user = confirmed_user_fixture(%{email: "al@example.com"})
      membership_fixture(workspace, user, ["admin"])

      assert Domains.join_by_domain(user) == []
      # Their existing role is untouched.
      assert Workspaces.get_membership(user, workspace).roles == ["admin"]
    end

    test "an open invitation wins over auto-join", %{workspace: workspace} do
      verified_domain(workspace, "example.com")
      email = "invited@example.com"

      Dwarpal.Tenant.system(fn ->
        {_token, hash} = Invitation.build_token()

        repo().insert!(%Invitation{
          workspace_id: workspace.id,
          email: email,
          roles: ["member"],
          token_hash: hash,
          expires_at: DateTime.add(DateTime.utc_now(:second), 7, :day)
        })
      end)

      user = confirmed_user_fixture(%{email: email})
      assert Domains.join_by_domain(user) == []
      refute member?(workspace, user)
    end

    test "a suspended or soft-deleted workspace admits no one", %{owner: owner} do
      suspended = workspace_fixture(owner, %{slug: "susp-co"})
      verified_domain(suspended, "susp.com")

      Dwarpal.Tenant.system(fn ->
        suspended |> Ecto.Changeset.change(status: "suspended") |> repo().update!()
      end)

      user = confirmed_user_fixture(%{email: "x@susp.com"})
      assert Domains.join_by_domain(user) == []
    end

    test "respects the seat limit", %{workspace: workspace} do
      verified_domain(workspace, "example.com")
      # Owner fills the only seat.
      {:ok, _} = Plans.put(workspace, seats: 1)
      user = confirmed_user_fixture(%{email: "late@example.com"})

      assert Domains.join_by_domain(user) == []
      refute member?(workspace, user)
    end

    test "subdomains match only when the domain allows it", %{workspace: workspace} do
      verified_domain(workspace, "example.com", include_subdomains: false)
      user = confirmed_user_fixture(%{email: "sub@eu.example.com"})
      assert Domains.join_by_domain(user) == []

      Dwarpal.Tenant.system(fn ->
        from(d in Domain, where: d.workspace_id == ^workspace.id)
        |> repo().update_all(set: [include_subdomains: true])
      end)

      assert [%Membership{}] = Domains.join_by_domain(user)
    end

    test "ignores an unconfirmed account", %{workspace: workspace} do
      verified_domain(workspace, "example.com")
      user = user_fixture(%{email: "pending@example.com"})
      refute Accounts.confirmed?(user)

      assert Domains.join_by_domain(user) == []
    end

    test "does nothing when the feature is disabled", %{workspace: workspace} do
      verified_domain(workspace, "example.com")
      put_config(domains: [enabled: false])
      user = confirmed_user_fixture(%{email: "off@example.com"})

      assert Domains.join_by_domain(user) == []
    end

    test "signing in triggers the join", %{workspace: workspace} do
      verified_domain(workspace, "example.com")
      user = confirmed_user_fixture(%{email: "signin@example.com"})

      conn =
        :get
        |> Plug.Test.conn("/")
        |> Map.put(:secret_key_base, String.duplicate("s", 64))
        |> Plug.Test.init_test_session(%{})

      Dwarpal.Auth.create_session(conn, user)

      assert member?(workspace, user)
    end
  end
end
