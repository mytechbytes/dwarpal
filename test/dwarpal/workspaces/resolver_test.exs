defmodule Dwarpal.Workspaces.ResolverTest do
  # Some tests change the global config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import Plug.Conn

  alias Dwarpal.{Scope, Workspaces}
  alias Dwarpal.Auth.LiveHooks
  alias Dwarpal.Workspaces.{NotFoundError, Plugs, Resolver}
  alias Dwarpal.Workspaces.Resolver.{Personal, Slug}

  # Finds the workspace from the first label of the host, to show that any
  # module can be one.
  defmodule HostResolver do
    @behaviour Dwarpal.Workspaces.Resolver

    @impl true
    def resolve(%{host: host}, _user) when is_binary(host),
      do: {:ok, host |> String.split(".") |> hd()}

    def resolve(_request, _user), do: :none
  end

  defp conn_for(user, params \\ %{}, host \\ "www.example.com") do
    :get
    |> Plug.Test.conn("/anywhere")
    |> Map.put(:host, host)
    |> Map.put(:secret_key_base, String.duplicate("s", 64))
    |> Plug.Test.init_test_session(%{})
    |> Phoenix.Controller.fetch_flash([])
    |> Map.put(:path_params, params)
    |> assign(:current_scope, Scope.for_user(user))
  end

  defp socket_for(user),
    do:
      %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, flash: %{}}}
      |> Phoenix.Component.assign(:current_scope, Scope.for_user(user))

  describe "Slug" do
    test "reads the slug parameter" do
      assert Slug.resolve(%{params: %{"slug" => "acme"}}, nil) == {:ok, "acme"}
    end

    test "has nothing without one" do
      assert Slug.resolve(%{params: %{}}, nil) == :none
      assert Slug.resolve(%{params: %{"slug" => 5}}, nil) == :none
      assert Slug.resolve(%{}, nil) == :none
    end

    test "paths use the configured prefix" do
      assert Slug.path("acme", "") == "/w/acme"
      assert Slug.path(%{slug: "acme"}, "/members") == "/w/acme/members"
    end
  end

  # A workspace on a host of its own.
  defmodule OwnHostResolver do
    @behaviour Dwarpal.Workspaces.Resolver

    @impl true
    def resolve(_request, _user), do: :none

    @impl true
    def path(_workspace, rest), do: rest

    @impl true
    def origin(%{slug: slug}), do: origin(slug)
    def origin(slug), do: "https://#{slug}.example.com"
  end

  describe "url/2 and link/2" do
    test "without an origin, are on the endpoint's host and stay a path" do
      assert Workspaces.url("acme", "/members") == "https://app.example.com/w/acme/members"
      assert Workspaces.link("acme", "/members") == "/w/acme/members"
    end

    test "with an origin, are on the workspace's host" do
      put_config(workspace: [resolver: OwnHostResolver])

      assert Workspaces.url(%{slug: "acme"}, "/members") == "https://acme.example.com/members"
      assert Workspaces.link("acme", "/members") == "https://acme.example.com/members"
      assert Workspaces.path("acme", "/members") == "/members"
    end
  end

  describe "Personal" do
    test "finds the user's own workspace, making it the first time" do
      user = confirmed_user_fixture()
      assert Workspaces.list_workspaces(user) == []

      assert {:ok, slug} = Personal.resolve(%{params: %{}}, user)
      assert {:ok, ^slug} = Personal.resolve(%{params: %{}}, user)
      assert [{%{slug: ^slug, personal_user_id: id}, _}] = Workspaces.list_workspaces(user)
      assert id == user.id
    end

    test "finds nothing for a user whose email is not verified" do
      user = user_fixture()
      assert Personal.resolve(%{params: %{}}, user) == :none
      assert Workspaces.list_workspaces(user) == []
    end

    test "leaves the workspace out of paths" do
      assert Personal.path(%{slug: "x"}, "") == "/"
      assert Personal.path("x", "/notes") == "/notes"
    end
  end

  describe "current/1" do
    test "is the slug resolver by default" do
      assert Resolver.current() == Slug
    end

    test "follows the tenancy mode, the config, and an explicit option, in that order of weight" do
      put_config(tenancy: :workspaces, workspace: [personal_workspace: true])
      assert Resolver.current() == Slug

      put_config(tenancy: :personal, workspace: [personal_workspace: true])
      assert Resolver.current() == Personal

      put_config(workspace: [resolver: HostResolver])
      assert Resolver.current() == HostResolver

      assert Resolver.current(resolver: Slug) == Slug
    end
  end

  describe "Subdomain" do
    alias Dwarpal.Workspaces.Resolver.Subdomain

    test "answers nothing when no base domain is configured" do
      assert Subdomain.resolve(%{host: "acme.app.com"}, nil) == :none
    end

    test "reads the leftmost label under the base domain, case-insensitively" do
      put_config(workspace: [subdomain: [base: "app.com", reserved: ["www"]]])

      assert Subdomain.resolve(%{host: "acme.app.com"}, nil) == {:ok, "acme"}
      assert Subdomain.resolve(%{host: "ACME.App.Com"}, nil) == {:ok, "acme"}
    end

    test "is strict about the base domain, reserved, unrelated and multi-label hosts" do
      put_config(workspace: [subdomain: [base: "app.com", reserved: ["www"]]])

      for host <- ["app.com", "www.app.com", "acme.other.com", "a.b.app.com"] do
        assert Subdomain.resolve(%{host: host}, nil) == :none
      end

      assert Subdomain.resolve(%{host: nil}, nil) == :none
      assert Subdomain.resolve(%{}, nil) == :none
    end

    test "leaves the workspace out of paths" do
      assert Subdomain.path(%{slug: "acme"}, "") == "/"
      assert Subdomain.path("acme", "/members") == "/members"
    end

    test "the plug loads the workspace named by the subdomain" do
      put_config(workspace: [resolver: Subdomain, subdomain: [base: "app.com"]])
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "tenant-two"})

      conn = Plugs.fetch_current_workspace(conn_for(owner, %{}, "tenant-two.app.com"), [])

      assert conn.assigns.current_scope.workspace.id == workspace.id
    end
  end

  describe "Dedicated (WS-15)" do
    alias Dwarpal.Workspaces.Resolver.Dedicated

    test "always resolves to the configured workspace, ignoring the request" do
      put_config(workspace: [dedicated: "acme"])

      assert Dedicated.resolve(%{params: %{"slug" => "other"}, host: "x.example.com"}, nil) ==
               {:ok, "acme"}

      assert Dedicated.resolve(%{}, nil) == {:ok, "acme"}
    end

    test "answers nothing when dedicated mode is off" do
      assert Dedicated.resolve(%{params: %{}}, nil) == :none
    end

    test "current/1 picks it from config, and keeps slug paths" do
      put_config(workspace: [dedicated: "acme"])
      assert Resolver.current() == Dedicated
      assert Workspaces.dedicated?() and Workspaces.dedicated() == "acme"

      # No path/2, so links keep the usual slug paths and the router is unchanged.
      assert Resolver.path(Dedicated, "acme", "/members") == "/w/acme/members"
      assert Workspaces.path("acme", "/members") == "/w/acme/members"
    end

    test "an explicit resolver still wins over dedicated config" do
      put_config(workspace: [dedicated: "acme", resolver: HostResolver])
      assert Resolver.current() == HostResolver
    end

    test "dedicated?/0 is false by default" do
      refute Workspaces.dedicated?()
      assert Workspaces.dedicated() == nil
    end

    test "the plug loads the one workspace for any request, membership enforced" do
      put_config(workspace: [dedicated: "only-tenant"])
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "only-tenant"})

      conn = Plugs.fetch_current_workspace(conn_for(owner, %{"slug" => "ignored"}), [])
      assert conn.assigns.current_scope.workspace.id == workspace.id

      outsider = confirmed_user_fixture()

      assert_raise NotFoundError, fn ->
        Plugs.fetch_current_workspace(conn_for(outsider, %{}), [])
      end
    end
  end

  describe "resolve/3 and path/3" do
    test "an answer that is not a slug is no answer" do
      defmodule Odd do
        def resolve(_, _), do: {:ok, ""}
      end

      assert Resolver.resolve(Odd, %{params: %{}}, nil) == :none
      assert Resolver.resolve(Slug, %{params: %{"slug" => "a"}}, nil) == {:ok, "a"}
    end

    test "a resolver with no path/2 gets the slug path" do
      assert Resolver.path(HostResolver, "acme", "/x") == "/w/acme/x"
      assert Resolver.path(Personal, "acme", "/x") == "/x"
    end

    test "Workspaces.path/2 uses the resolver in use" do
      assert Workspaces.path("acme", "/x") == "/w/acme/x"

      put_config(tenancy: :personal, workspace: [personal_workspace: true])
      assert Workspaces.path("acme", "/x") == "/x"
      assert Workspaces.path(%Workspaces.Workspace{slug: "acme"}) == "/"
    end
  end

  describe "the plug" do
    test "the personal resolver needs no slug" do
      user = confirmed_user_fixture()
      conn = Plugs.fetch_current_workspace(conn_for(user), resolver: Personal)

      scope = conn.assigns.current_scope
      assert scope.workspace.personal_user_id == user.id
      assert scope.membership.roles == ["owner"]
      assert scope.permissions == :all
    end

    test "a user cannot reach another user's personal workspace" do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner)

      # A resolver may name any slug; the membership check still applies.
      defmodule Names do
        def resolve(%{params: %{"slug" => slug}}, _user), do: {:ok, slug}
      end

      outsider = confirmed_user_fixture()

      assert_raise NotFoundError, fn ->
        Plugs.fetch_current_workspace(conn_for(outsider, %{"slug" => workspace.slug}),
          resolver: Names
        )
      end
    end

    test "a custom resolver can use the host" do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "tenant-one"})

      conn =
        Plugs.fetch_current_workspace(conn_for(owner, %{}, "tenant-one.example.com"),
          resolver: HostResolver
        )

      assert conn.assigns.current_scope.workspace.id == workspace.id
    end

    test "a request the resolver has no answer for is a 404" do
      owner = confirmed_user_fixture()

      assert_raise NotFoundError, fn ->
        Plugs.fetch_current_workspace(conn_for(owner, %{}, nil), resolver: HostResolver)
      end

      assert_raise NotFoundError, fn -> Plugs.fetch_current_workspace(conn_for(owner), []) end
    end

    test "the config's resolver is used when the pipeline gives none" do
      user = confirmed_user_fixture()
      put_config(tenancy: :personal, workspace: [personal_workspace: true])

      conn = Plugs.fetch_current_workspace(conn_for(user), [])
      assert conn.assigns.current_scope.workspace.personal_user_id == user.id
    end

    test "a visitor is sent to sign in" do
      conn = conn_for(nil)
      conn = Plugs.fetch_current_workspace(conn, resolver: Personal)
      assert conn.halted
    end
  end

  describe "the LiveView hook" do
    test "{:require_workspace, resolver: Personal} loads the personal workspace" do
      user = confirmed_user_fixture()

      assert {:cont, socket} =
               LiveHooks.on_mount(
                 {:require_workspace, resolver: Personal},
                 %{},
                 %{},
                 socket_for(user)
               )

      assert socket.assigns.current_scope.workspace.personal_user_id == user.id
    end

    test "the plain hook still finds the workspace by slug" do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner)

      assert {:cont, socket} =
               LiveHooks.on_mount(
                 :require_workspace,
                 %{"slug" => workspace.slug},
                 %{},
                 socket_for(owner)
               )

      assert socket.assigns.current_scope.workspace.id == workspace.id
    end

    test "no answer from the resolver is a 404, and a visitor is sent to sign in" do
      assert_raise NotFoundError, fn ->
        LiveHooks.on_mount(
          {:require_workspace, resolver: HostResolver},
          %{},
          %{},
          socket_for(confirmed_user_fixture())
        )
      end

      assert {:halt, socket} =
               LiveHooks.on_mount(
                 {:require_workspace, resolver: Personal},
                 %{},
                 %{},
                 socket_for(nil)
               )

      assert {:redirect, %{to: "/users/log-in"}} = socket.redirected
    end
  end
end
