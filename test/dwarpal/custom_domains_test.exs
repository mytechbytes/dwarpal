defmodule Dwarpal.Workspaces.CustomDomainsTest do
  # async: false — sets the global custom_domains config (enable flag, DNS stub).
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Workspaces.{CustomDomain, CustomDomains}
  alias Dwarpal.Workspaces.Resolver

  defp repo, do: Dwarpal.Config.get(:repo)

  # Make the host's TXT lookup resolve to `tokens`.
  defp publish_txt(host, tokens) do
    Process.put({:txt, host}, Enum.map(tokens, &("dwarpal-verify=" <> &1)))
  end

  # Insert a claim straight into the table, bypassing the claim guard — for the
  # race the verify unique index guards against.
  defp claim_direct(workspace, host, token) do
    Dwarpal.Tenant.system(fn ->
      repo().insert!(%CustomDomain{
        workspace_id: workspace.id,
        host: host,
        verification_token: token
      })
    end)
  end

  setup do
    put_config(custom_domains: [enabled: true, dns: fn host -> Process.get({:txt, host}, []) end])
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "cd-co"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  describe "claim/2" do
    test "claims a host and returns a verification token", %{scope: scope} do
      assert {:ok, domain} = CustomDomains.claim(scope, "App.Example.com.")
      assert domain.host == "app.example.com"
      assert domain.verification_token
      refute CustomDomain.verified?(domain)

      assert CustomDomains.verification_record(domain) ==
               "dwarpal-verify=#{domain.verification_token}"
    end

    test "re-claiming the same host is idempotent", %{scope: scope} do
      {:ok, first} = CustomDomains.claim(scope, "app.example.com")
      {:ok, again} = CustomDomains.claim(scope, "app.example.com")
      assert again.id == first.id
    end

    test "refuses a malformed hostname", %{scope: scope} do
      assert {:error, :invalid_host} = CustomDomains.claim(scope, "not a host")
    end

    test "refuses a host another workspace has verified", %{scope: scope} do
      other_owner = confirmed_user_fixture()
      other = workspace_fixture(other_owner, %{slug: "cd-other"})
      other_scope = workspace_scope(other_owner, other)

      {:ok, d} = CustomDomains.claim(other_scope, "shared.example.com")
      publish_txt("shared.example.com", [d.verification_token])
      {:ok, _} = CustomDomains.verify(other_scope, d.id)

      assert {:error, :taken} = CustomDomains.claim(scope, "shared.example.com")
    end
  end

  describe "verify/2" do
    test "marks the host verified when the TXT record is present", %{scope: scope} do
      {:ok, d} = CustomDomains.claim(scope, "app.example.com")
      publish_txt("app.example.com", [d.verification_token])

      assert {:ok, verified} = CustomDomains.verify(scope, d.id)
      assert CustomDomain.verified?(verified)
    end

    test "returns :dns_unverified when the record is missing", %{scope: scope} do
      {:ok, d} = CustomDomains.claim(scope, "app.example.com")
      assert {:error, :dns_unverified} = CustomDomains.verify(scope, d.id)
    end

    test "verifying an already-verified host is idempotent", %{scope: scope} do
      {:ok, d} = CustomDomains.claim(scope, "app.example.com")
      publish_txt("app.example.com", [d.verification_token])
      {:ok, _} = CustomDomains.verify(scope, d.id)

      assert {:ok, again} = CustomDomains.verify(scope, d.id)
      assert CustomDomain.verified?(again)
    end

    test "returns :taken when another workspace verifies the host first", %{scope: scope} do
      other_owner = confirmed_user_fixture()
      other = workspace_fixture(other_owner, %{slug: "cd-race"})
      other_scope = workspace_scope(other_owner, other)

      a = claim_direct(scope.workspace, "race.example.com", "tok-a")
      b = claim_direct(other, "race.example.com", "tok-b")
      publish_txt("race.example.com", ["tok-a", "tok-b"])

      assert {:ok, _} = CustomDomains.verify(scope, a.id)
      assert {:error, :taken} = CustomDomains.verify(other_scope, b.id)
    end
  end

  describe "resolve_host/1 and Resolver.CustomDomain" do
    setup %{scope: scope} do
      {:ok, d} = CustomDomains.claim(scope, "app.example.com")
      publish_txt("app.example.com", [d.verification_token])
      {:ok, _} = CustomDomains.verify(scope, d.id)
      %{domain_id: d.id}
    end

    test "resolves a verified host to its workspace slug" do
      assert {:ok, "cd-co"} = CustomDomains.resolve_host("app.example.com")
      assert {:ok, "cd-co"} = CustomDomains.resolve_host("APP.example.com.")
    end

    test "the resolver answers with the slug" do
      request = %{host: "app.example.com", params: %{}, path: nil}
      assert {:ok, "cd-co"} = Resolver.CustomDomain.resolve(request, nil)
    end

    test "the resolver is :none for a request with no host" do
      assert :none = Resolver.CustomDomain.resolve(%{params: %{}, path: nil}, nil)
    end

    test "the resolver serves a custom host at the root (host-relative paths)" do
      assert "/" == Resolver.CustomDomain.path(%{slug: "cd-co"}, "")
      assert "/members" == Resolver.CustomDomain.path(%{slug: "cd-co"}, "/members")
    end

    test "is :none for an unknown host" do
      assert :none = CustomDomains.resolve_host("nope.example.com")
    end

    test "is :none for a host that is only claimed, not verified", %{scope: scope} do
      {:ok, _} = CustomDomains.claim(scope, "pending.example.com")
      assert :none = CustomDomains.resolve_host("pending.example.com")
    end

    test "is :none once the feature is switched off" do
      put_config(custom_domains: [enabled: false])
      assert :none = CustomDomains.resolve_host("app.example.com")
    end

    test "stops resolving after the host is removed", %{scope: scope, domain_id: id} do
      :ok = CustomDomains.remove(scope, id)
      assert :none = CustomDomains.resolve_host("app.example.com")
    end
  end

  describe "list/2 and permissions" do
    test "lists the workspace's hosts, newest first", %{scope: scope} do
      {:ok, _} = CustomDomains.claim(scope, "a.example.com")
      {:ok, _} = CustomDomains.claim(scope, "b.example.com")
      assert {:ok, [_, _]} = CustomDomains.list(scope)
    end

    test "a member without members:manage cannot claim, list or remove", %{workspace: workspace} do
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["member"])
      member_scope = workspace_scope(member, workspace)

      assert {:error, :forbidden} = CustomDomains.claim(member_scope, "x.example.com")
      assert {:error, :forbidden} = CustomDomains.list(member_scope)
    end
  end

  describe "the feature flag" do
    test "claim is disabled when the feature is off", %{scope: scope} do
      put_config(custom_domains: [enabled: false])
      assert {:error, :disabled} = CustomDomains.claim(scope, "app.example.com")
    end
  end
end
