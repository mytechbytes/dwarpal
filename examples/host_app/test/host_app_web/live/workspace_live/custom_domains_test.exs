defmodule HostAppWeb.WorkspaceLive.CustomDomainsTest do
  # async: false — enables the custom_domains feature via global config.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers
  import Ecto.Query

  alias Dwarpal.Workspaces.CustomDomain

  setup %{conn: conn} do
    # The DNS stub reads the claimed host's token from the DB, so it works across
    # the LiveView process and makes "verify" succeed.
    dns = fn host ->
      case Dwarpal.Tenant.system(fn ->
             HostApp.Repo.one(from c in CustomDomain, where: c.host == ^host)
           end) do
        %CustomDomain{verification_token: token} -> ["dwarpal-verify=#{token}"]
        _ -> []
      end
    end

    original = Dwarpal.Config.get()
    custom = Keyword.merge(original[:custom_domains] || [], enabled: true, dns: dns)
    Dwarpal.Config.load!(Keyword.put(original, :custom_domains, custom))
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "cd-host", name: "CD Host"})
    %{conn: log_in_user(conn, owner), owner: owner, workspace: workspace}
  end

  test "claims, verifies and removes a custom domain", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/w/cd-host/custom-domains")
    assert has_element?(lv, "#no_custom_domains")

    lv |> form("#claim_form", %{"host" => "app.example.com"}) |> render_submit()
    assert has_element?(lv, "code", "dwarpal-verify=")
    refute has_element?(lv, "#no_custom_domains")

    domain = HostApp.Repo.one(from c in CustomDomain, where: c.host == "app.example.com")

    lv |> element("#custom_domain_#{domain.id} button", "Verify") |> render_click()
    assert has_element?(lv, "#custom_domain_#{domain.id}", "Verified")

    lv |> element("#custom_domain_#{domain.id} button", "Remove") |> render_click()
    assert has_element?(lv, "#no_custom_domains")
  end

  test "shows a notice when the feature is off", %{conn: conn} do
    original = Dwarpal.Config.get()
    custom = Keyword.merge(original[:custom_domains] || [], enabled: false)
    Dwarpal.Config.load!(Keyword.put(original, :custom_domains, custom))
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    {:ok, lv, _} = live(conn, ~p"/w/cd-host/custom-domains")
    assert has_element?(lv, "#custom_domains_disabled")
  end

  test "a member without members:manage is turned away", %{conn: conn, workspace: workspace} do
    member = confirmed_user_fixture()
    membership_fixture(workspace, member, ["member"])

    assert_raise Dwarpal.ForbiddenError, fn ->
      conn |> log_in_user(member) |> live(~p"/w/cd-host/custom-domains")
    end
  end
end
