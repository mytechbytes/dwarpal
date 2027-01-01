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

  test "the workspace routes are mounted at the root of the host" do
    paths = compile_router(Subdomain, "/dashboard", ~s|workspace_path: "/"|) |> route_paths()

    assert "/dashboard" in paths
    assert "/members" in paths
    refute Enum.any?(paths, &String.starts_with?(&1, "/w/:slug"))
  end

  test "routes at the root do not compile with the slug resolver" do
    assert_raise ArgumentError, ~r/:slug/, fn ->
      compile_router(Resolver.Slug, "/", ~s|workspace_path: "/"|)
    end
  end

  test "a former name redirects to the workspace's new host" do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "old-name"})
    scope = workspace_scope(owner, workspace)
    {:ok, _} = Workspaces.update_workspace(scope, %{slug: "new-name"})

    conn =
      :get
      |> Plug.Test.conn("/members")
      |> Map.put(:host, "old-name.example.com")
      |> assign(:current_scope, Scope.for_user(owner))
      |> Plugs.fetch_current_workspace([])

    assert conn.halted
    assert get_resp_header(conn, "location") == ["https://new-name.example.com/members"]
  end

  test "signing in lands on the last workspace's host" do
    user = confirmed_user_fixture()
    workspace = workspace_fixture(user, %{slug: "landing"})
    user = Workspaces.touch_last_used(user, workspace)

    assert Workspaces.landing_path(user) == "https://landing.example.com/dashboard"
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

  # Compiles a router the way a host's would be, under the given configuration.
  defp compile_router(resolver, dashboard_path, options) do
    original = Application.get_env(:dwarpal, :workspace)
    on_exit(fn -> restore(original) end)

    Application.put_env(:dwarpal, :workspace,
      resolver: resolver,
      dashboard_path: dashboard_path
    )

    name = "Dwarpal.CompiledRouter#{System.unique_integer([:positive])}"

    Code.compile_string("""
    defmodule #{name} do
      use Phoenix.Router
      import Phoenix.LiveView.Router
      import Dwarpal.Auth
      import Dwarpal.Workspaces.Plugs
      import Dwarpal.Web.Router

      pipeline :browser do
      end

      pipeline :api do
      end

      pipeline :api_authenticated do
      end

      dwarpal_routes(#{options})
    end
    """)

    Module.concat([name])
  end

  defp route_paths(router), do: Enum.map(router.__routes__(), & &1.path)

  defp restore(nil), do: Application.delete_env(:dwarpal, :workspace)
  defp restore(value), do: Application.put_env(:dwarpal, :workspace, value)
end
