defmodule HostAppWeb.WorkspaceLive.DomainsTest do
  # async: false — enables the domains feature via global config.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers
  import Ecto.Query

  alias Dwarpal.Workspaces.{Domain, Domains}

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

    # Claim, in the drawer.
    lv |> element("#claim_domain_button") |> render_click()
    lv |> form("#claim_form", %{"domain" => "example.com"}) |> render_submit()
    refute has_element?(lv, "#claim_form")
    refute has_element?(lv, "#no_domains")

    domain = HostApp.Repo.one(from d in Domain, where: d.domain == "example.com")

    # The record to publish carries the real token, not a placeholder.
    assert has_element?(lv, "code", "dwarpal-verify=#{domain.verification_token}")

    # Verify (the DNS stub returns the right record).
    lv |> element("#domain_actions_#{domain.id} button", "Verify") |> render_click()
    assert has_element?(lv, "#domain_#{domain.id}", "Verified")

    # Turn on auto-join, from the row's drawer.
    lv |> element("#domain_actions_#{domain.id} button", "Joining") |> render_click()

    lv
    |> form("#policy_#{domain.id}", %{"auto_join" => "on", "join_role" => "member"})
    |> render_submit()

    assert HostApp.Repo.reload(domain).auto_join

    # Remove.
    lv |> element("#domain_actions_#{domain.id} button", "Remove") |> render_click()
    assert has_element?(lv, "#no_domains")
  end

  test "rejects a public provider", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/w/dom-host/domains")
    lv |> element("#claim_domain_button") |> render_click()

    assert lv |> form("#claim_form", %{"domain" => "gmail.com"}) |> render_submit() =~
             "Public email providers"

    # The drawer stays open, with what was typed to fix.
    assert has_element?(lv, "#claim_form")
  end

  test "filters by status and searches by name", %{conn: conn, owner: owner, workspace: workspace} do
    scope = workspace_scope(owner, workspace)
    {:ok, _} = Domains.claim_domain(scope, "alpha.example.com")
    {:ok, _} = Domains.claim_domain(scope, "beta.example.org")

    {:ok, lv, _} = live(conn, ~p"/w/dom-host/domains")
    assert has_element?(lv, "#domains", "alpha.example.com")
    assert has_element?(lv, "#domains", "beta.example.org")

    lv |> element("#domain_search") |> render_change(%{"q" => "alpha"})
    assert_patch(lv, ~p"/w/dom-host/domains?q=alpha")
    refute has_element?(lv, "#domains", "beta.example.org")
    assert has_element?(lv, "#applied_filters", "alpha")

    {:ok, lv, _} = live(conn, ~p"/w/dom-host/domains?status[]=verified")
    assert render(lv) =~ "No domains match"
    assert has_element?(lv, "#applied_filters", "Verified")
  end

  test "needs members:manage", %{conn: conn, workspace: workspace} do
    viewer = confirmed_user_fixture()
    membership_fixture(workspace, viewer, ["viewer"])

    assert_raise Dwarpal.ForbiddenError, fn ->
      conn |> log_in_user(viewer) |> live(~p"/w/dom-host/domains")
    end
  end
end
