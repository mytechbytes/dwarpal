defmodule Dwarpal.Workspaces.HostsResolverTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Settings, TestRepo, Workspaces}
  alias Dwarpal.Workspaces.{CustomDomain, CustomDomains}
  alias Dwarpal.Workspaces.Resolver.Hosts

  setup do
    put_config(
      workspace: [
        resolver: Hosts,
        dashboard_path: "/dashboard",
        subdomain: [base: "example.com", reserved: ["www"]]
      ]
    )

    enable_custom_domains(true)
    workspace = workspace_fixture(confirmed_user_fixture(), %{slug: "acme"})
    %{workspace: workspace}
  end

  defp enable_custom_domains(value) do
    {:ok, _} = Settings.put("custom_domains.enabled", value)
  end

  # Inserted directly: proving a domain needs a DNS record.
  defp claim(workspace, host, verified_at, live_at \\ :same) do
    TestRepo.insert!(%CustomDomain{
      workspace_id: workspace.id,
      host: host,
      verification_token: "token-" <> host,
      verified_at: verified_at,
      live_at: if(live_at == :same, do: verified_at, else: live_at)
    })
  end

  defp resolve(host), do: Hosts.resolve(%{host: host, params: %{}, path: "/"}, nil)

  test "a subdomain and a verified domain both find the workspace", %{workspace: workspace} do
    claim(workspace, "billing.shop.test", ~U[2027-01-01 00:00:00Z])

    assert resolve("acme.example.com") == {:ok, "acme"}
    assert resolve("billing.shop.test") == {:ok, "acme"}
    assert resolve("other.shop.test") == :none
  end

  test "links use the first verified domain, and the subdomain without one", ctx do
    assert Workspaces.link("acme", "/members") == "https://acme.example.com/members"

    claim(ctx.workspace, "later.shop.test", ~U[2027-01-02 00:00:00Z])
    claim(ctx.workspace, "first.shop.test", ~U[2027-01-01 00:00:00Z])

    assert Workspaces.link("acme", "/members") == "https://first.shop.test/members"
    assert Workspaces.link(ctx.workspace) == "https://first.shop.test/dashboard"
  end

  test "an unverified domain neither routes nor appears in links", %{workspace: workspace} do
    claim(workspace, "pending.shop.test", nil)

    assert resolve("pending.shop.test") == :none
    assert Hosts.origin("acme") == "https://acme.example.com"
    refute CustomDomains.allowed_origin?(URI.parse("https://pending.shop.test"))
  end

  test "links wait until a verified domain has served a request", %{workspace: workspace} do
    claim(workspace, "billing.shop.test", ~U[2027-01-01 00:00:00Z], nil)

    assert resolve("billing.shop.test") == {:ok, "acme"}
    assert Hosts.origin("acme") == "https://acme.example.com"

    assert CustomDomains.mark_live("Billing.Shop.Test") == :ok
    assert Hosts.origin("acme") == "https://billing.shop.test"
  end

  test "an unverified domain cannot be marked live", %{workspace: workspace} do
    claim(workspace, "pending.shop.test", nil)

    assert CustomDomains.mark_live("pending.shop.test") == :ok
    assert TestRepo.get_by!(CustomDomain, host: "pending.shop.test").live_at == nil
  end

  test "switching the feature off stops routing and links", %{workspace: workspace} do
    claim(workspace, "billing.shop.test", ~U[2027-01-01 00:00:00Z])
    enable_custom_domains(false)

    assert resolve("billing.shop.test") == :none
    assert Hosts.origin("acme") == "https://acme.example.com"
    assert resolve("acme.example.com") == {:ok, "acme"}
  end

  test "a claimed domain cannot take over one of the app's own hosts", %{workspace: workspace} do
    other = workspace_fixture(confirmed_user_fixture(), %{slug: "victim"})
    claim(workspace, "victim.example.com", ~U[2027-01-01 00:00:00Z])

    assert resolve("victim.example.com") == {:ok, other.slug}
    assert resolve("example.com") == :none
  end

  test "connections are accepted from the app's hosts and verified domains", ctx do
    claim(ctx.workspace, "billing.shop.test", ~U[2027-01-01 00:00:00Z])

    for origin <- ~w(https://example.com https://acme.example.com https://billing.shop.test) do
      assert CustomDomains.allowed_origin?(URI.parse(origin)), origin
    end

    for origin <- ~w(https://evil.test https://example.com.evil.test https://notexample.com) do
      refute CustomDomains.allowed_origin?(URI.parse(origin)), origin
    end

    refute CustomDomains.allowed_origin?(URI.parse("null"))
  end
end
