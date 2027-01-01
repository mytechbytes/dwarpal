defmodule Dwarpal.Workspaces.SubdomainModeTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import Plug.Conn

  alias Dwarpal.{Scope, Workspaces}
  alias Dwarpal.Workspaces.{LegacyPaths, NotFoundError, Plugs, Resolver, Workspace}
  alias Dwarpal.Workspaces.Resolver.Subdomain

  setup do
    put_config(
      workspace: [
        resolver: Subdomain,
        dashboard_path: "/dashboard",
        subdomain: [base: "example.com", reserved: ["www", "staging"]]
      ]
    )
  end

  defp request(method, path, options \\ []),
    do: method |> Plug.Test.conn(path) |> LegacyPaths.call(LegacyPaths.init(options))

  test "paths leave the slug out, and links carry the host" do
    assert Workspaces.path("acme") == "/dashboard"
    assert Workspaces.path("acme", "/members") == "/members"
    assert Subdomain.origin("acme") == "https://acme.example.com"
    assert Workspaces.link("acme", "/members") == "https://acme.example.com/members"
  end

  test "a reserved subdomain is not a workspace's name" do
    assert "staging" in Workspace.reserved_slugs()
    refute Workspace.valid_slug?("staging")
  end

  test "old addresses move to the workspace's host" do
    conn = request(:get, "/w/acme/members?page=2")

    assert conn.status == 302
    assert get_resp_header(conn, "location") == ["https://acme.example.com/members?page=2"]

    assert get_resp_header(request(:get, "/w/acme"), "location") ==
             ["https://acme.example.com/dashboard"]
  end

  test "a write keeps its method, and the redirect can be made permanent" do
    assert request(:post, "/w/acme/members").status == 307
    assert request(:post, "/w/acme/members", permanent: true).status == 308
    assert request(:get, "/w/acme", permanent: true).status == 301
  end

  test "other paths, and a slug that is not a label, are left alone" do
    refute request(:get, "/workspaces").halted
    refute request(:get, "/api/v1/w/acme").halted
    refute request(:get, "/w/evil.test%2F/members").halted
  end

  test "nothing is redirected with the slug resolver" do
    put_config(workspace: [resolver: Resolver.Slug])
    refute request(:get, "/w/acme/members").halted
  end

  test "a workspace page on the main host goes to the list" do
    user = confirmed_user_fixture()

    conn =
      :get
      |> Plug.Test.conn("/members")
      |> Map.put(:host, "example.com")
      |> assign(:current_scope, Scope.for_user(user))
      |> Plugs.fetch_current_workspace([])

    assert get_resp_header(conn, "location") == ["/workspaces"]

    assert_raise NotFoundError, fn ->
      :post
      |> Plug.Test.conn("/members")
      |> Map.put(:host, "example.com")
      |> assign(:current_scope, Scope.for_user(user))
      |> Plugs.fetch_current_workspace([])
    end
  end

  test "routes that disagree with the resolver do not compile" do
    original = Application.get_env(:dwarpal, :workspace)
    on_exit(fn -> restore(original) end)
    Application.put_env(:dwarpal, :workspace, resolver: Subdomain)

    assert_raise ArgumentError, ~r/workspace_path/, fn ->
      Code.compile_string("""
      defmodule Dwarpal.MismatchedRouter do
        use Phoenix.Router
        import Dwarpal.Web.Router
        dwarpal_routes()
      end
      """)
    end
  end

  defp restore(nil), do: Application.delete_env(:dwarpal, :workspace)
  defp restore(value), do: Application.put_env(:dwarpal, :workspace, value)
end
