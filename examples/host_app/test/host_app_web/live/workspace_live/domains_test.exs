defmodule HostAppWeb.WorkspaceLive.DomainsTest do
  # async: false — enables the domains feature via global config.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers
  import Ecto.Query

  alias Dwarpal.Workspaces.Domain

  setup %{conn: conn} do
    # The DNS stub reads the claimed domain's token from the DB, so it works
    # across the LiveView process and makes "verify" succeed.
    dns = fn domain ->
      case Dwarpal.Tenant.system(fn ->
             HostApp.Repo.one(from d in Domain, where: d.domain == ^domain)
           end) do
        %Domain{verification_token: token} -> ["dwarpal-verify=#{token}"]
        _ -> []
      end
    end

    # Enable the feature for this (async: false) test; restore afterwards.
    original = Dwarpal.Config.get()
    domains = Keyword.merge(original[:domains] || [], enabled: true, dns: dns)
    Dwarpal.Config.load!(Keyword.put(original, :domains, domains))
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "dom-host", name: "Dom Host"})
    %{conn: log_in_user(conn, owner), owner: owner, workspace: workspace}
  end

  test "claims, verifies, configures and removes a domain", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/w/dom-host/domains")
    assert has_element?(lv, "#no_domains")

    # Claim.
    lv |> form("#claim_form", %{"domain" => "example.com"}) |> render_submit()
    assert has_element?(lv, "code", "dwarpal-verify=")
    refute has_element?(lv, "#no_domains")

    domain = HostApp.Repo.one(from d in Domain, where: d.domain == "example.com")

    # Verify (the DNS stub returns the right record).
    lv |> element("#domain_#{domain.id} button", "Verify") |> render_click()
    assert has_element?(lv, "#domain_#{domain.id}", "Verified")

    # Turn on auto-join.
    lv
    |> form("#policy_#{domain.id}", %{"auto_join" => "on", "join_role" => "member"})
    |> render_submit()

    assert HostApp.Repo.reload(domain).auto_join

    # Remove.
    lv |> element("#domain_#{domain.id} button", "Remove") |> render_click()
    assert has_element?(lv, "#no_domains")
  end

  test "rejects a public provider", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/w/dom-host/domains")

    assert lv |> form("#claim_form", %{"domain" => "gmail.com"}) |> render_submit() =~
             "Public email providers"
  end

  test "needs members:manage", %{conn: conn, workspace: workspace} do
    viewer = confirmed_user_fixture()
    membership_fixture(workspace, viewer, ["viewer"])

    assert_raise Dwarpal.ForbiddenError, fn ->
      conn |> log_in_user(viewer) |> live(~p"/w/dom-host/domains")
    end
  end
end
