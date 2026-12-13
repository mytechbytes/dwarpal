defmodule Dwarpal.AppsTest do
  # Declares apps through global config, and uses PubSub.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import Phoenix.Component, only: [assign: 3]

  alias Dwarpal.{Apps, Config, Scope, Tenant, Workspaces}
  alias Dwarpal.Apps.{NotEnabledError, WorkspaceApp}
  alias Dwarpal.Auth.LiveHooks
  alias Dwarpal.Workspaces.Plugs
  alias Phoenix.LiveView.Lifecycle

  @apps [
    gst: [name: "GST", permissions: ["invoice:create", "invoice:read"], default: true],
    quotes: [name: "Quotes", permissions: ["quote:create"], default: false],
    notes: [name: "Notes"]
  ]

  setup do
    put_config(
      apps: @apps,
      roles: [member: ["invoice:create", "invoice:read", "quote:create", "settings:edit"]]
    )

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme", slug: "apps-co"})

    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp add(workspace, roles) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user, roles)
    user
  end

  describe "config" do
    test "no apps by default" do
      assert {:ok, config} = Config.validate(repo: Dwarpal.TestRepo)
      assert config[:apps] == []
    end

    test "an app has a name, permissions and a default, which is on" do
      assert {:ok, config} = Config.validate(repo: Dwarpal.TestRepo, apps: @apps)
      notes = config[:apps][:notes]
      assert {notes[:name], notes[:permissions], notes[:default]} == {"Notes", [], true}
    end

    test "needs a name" do
      assert {:error, error} =
               Config.validate(repo: Dwarpal.TestRepo, apps: [gst: [default: true]])

      assert Exception.message(error) =~ "name"
    end

    test "permissions must look like resource:action" do
      assert {:error, error} =
               Config.validate(
                 repo: Dwarpal.TestRepo,
                 apps: [gst: [name: "GST", permissions: ["bad"]]]
               )

      assert Exception.message(error) =~ "resource:action"

      assert {:error, _} =
               Config.validate(
                 repo: Dwarpal.TestRepo,
                 apps: [gst: [name: "GST", permissions: :all]]
               )
    end

    test "app ids are lowercase words" do
      assert {:error, error} =
               Config.validate(repo: Dwarpal.TestRepo, apps: [{:"Bad-Id", [name: "x"]}])

      assert Exception.message(error) =~ "app id"
    end

    test "two apps cannot own the same permission" do
      assert {:error, error} =
               Config.validate(
                 repo: Dwarpal.TestRepo,
                 apps: [
                   a: [name: "A", permissions: ["thing:do"]],
                   b: [name: "B", permissions: ["thing:do"]]
                 ]
               )

      assert Exception.message(error) =~ "claimed by several apps"
    end

    test "an app cannot own the permissions Dwarpal checks itself" do
      for permission <- ["apps:manage", "members:manage"] do
        assert {:error, error} =
                 Config.validate(
                   repo: Dwarpal.TestRepo,
                   apps: [a: [name: "A", permissions: [permission]]]
                 )

        assert Exception.message(error) =~ "cannot own"
      end
    end
  end

  describe "registry" do
    test "lists apps with their settings" do
      assert [%{id: "gst", name: "GST", default: true}, %{id: "quotes"}, %{id: "notes"}] =
               Apps.registry()
    end

    test "get/1 takes an atom or a string" do
      assert %{name: "GST"} = Apps.get(:gst)
      assert %{name: "GST"} = Apps.get("gst")
      assert Apps.get(:nope) == nil
      assert Apps.get(nil) == nil
      assert Apps.get(42) == nil
    end

    test "default_ids/0 holds the apps that start on" do
      assert Apps.default_ids() == MapSet.new(["gst", "notes"])
    end

    test "owner/1 finds the app that owns a permission" do
      assert Apps.owner("invoice:create") == "gst"
      assert Apps.owner("quote:create") == "quotes"
      assert Apps.owner("settings:edit") == nil
    end
  end

  describe "a workspace's apps" do
    test "start at the defaults", %{scope: scope} do
      assert Apps.enabled?(scope, :gst)
      assert Apps.enabled?(scope, "notes")
      refute Apps.enabled?(scope, :quotes)

      assert [
               %{id: "gst", enabled?: true},
               %{id: "quotes", enabled?: false},
               %{id: "notes", enabled?: true}
             ] =
               Apps.list(scope)
    end

    test "unknown apps and scopes outside a workspace are off", %{scope: scope} do
      refute Apps.enabled?(scope, :nope)
      refute Apps.enabled?(Scope.for_user(scope.user), :gst)
      refute Apps.enabled?(nil, :gst)
    end

    test "enable and disable are saved and survive a reload", %{
      owner: owner,
      workspace: workspace,
      scope: scope
    } do
      assert {:ok, %{id: "quotes", enabled?: true}} = Apps.enable(scope, :quotes)
      assert {:ok, %{id: "gst", enabled?: false}} = Apps.disable(scope, "gst")

      fresh = workspace_scope(owner, workspace)
      assert Apps.enabled?(fresh, :quotes)
      refute Apps.enabled?(fresh, :gst)
      assert Apps.enabled?(fresh, :notes)

      assert [%{id: "gst", enabled?: false}, %{id: "quotes", enabled?: true}, _] =
               Apps.list(scope)
    end

    test "switching again changes the one saved choice", %{scope: scope, workspace: workspace} do
      {:ok, _} = Apps.disable(scope, :gst)
      {:ok, _} = Apps.enable(scope, :gst)
      {:ok, _} = Apps.disable(scope, :gst)

      rows = TestRepo.all(from a in WorkspaceApp, where: a.workspace_id == ^workspace.id)
      assert [%{app: "gst", enabled: false, updated_by_id: id}] = rows
      assert id == scope.user.id
    end

    test "each workspace has its own choices", %{owner: owner, scope: scope} do
      other = workspace_fixture(owner, %{slug: "other-apps"})
      {:ok, _} = Apps.disable(scope, :gst)

      assert Apps.enabled?(workspace_scope(owner, other), :gst)

      refute Apps.enabled?(
               workspace_scope(owner, Workspaces.get_workspace(scope.workspace.id)),
               :gst
             )
    end

    test "unknown apps cannot be switched", %{scope: scope} do
      assert {:error, :unknown_app} = Apps.enable(scope, :nope)
      assert {:error, :unknown_app} = Apps.disable(scope, "nope")
    end

    test "the plan's app list gates which apps may be switched on (AP-03)", %{
      scope: scope,
      workspace: workspace
    } do
      {:ok, _} = Dwarpal.Plans.put(workspace, apps: ["gst", "quotes"])

      assert {:ok, %{enabled?: true}} = Apps.enable(scope, :quotes)
      assert {:error, :app_not_in_plan} = Apps.enable(scope, :notes)
    end

    test "a downgrade keeps enabled apps running; only new ones are refused (AP-03)", %{
      scope: scope,
      workspace: workspace
    } do
      {:ok, _} = Apps.enable(scope, :quotes)
      {:ok, _} = Apps.enable(scope, :notes)

      # Billing downgrades to a plan without quotes/notes.
      {:ok, _} = Dwarpal.Plans.put(workspace, apps: ["gst"])
      fresh = workspace_scope(scope.user, workspace)

      # Already-on apps stay on, and disabling one still works.
      assert Apps.enabled?(fresh, :quotes)
      assert {:ok, %{enabled?: false}} = Apps.disable(scope, :quotes)

      # But it cannot be switched back on, nor any other disallowed app.
      assert {:error, :app_not_in_plan} = Apps.enable(scope, :quotes)
      assert {:ok, %{enabled?: true}} = Apps.enable(scope, :gst)
    end

    test "a choice for an app that left the config is ignored", %{
      scope: scope,
      workspace: workspace
    } do
      TestRepo.insert!(%WorkspaceApp{workspace_id: workspace.id, app: "retired", enabled: true})

      assert Apps.load_enabled(workspace.id) == MapSet.new(["gst", "notes"])
      assert Enum.map(Apps.list(scope), & &1.id) == ["gst", "quotes", "notes"]
    end

    test "loading a scope costs one extra query for the apps, and none without apps", %{
      owner: owner,
      workspace: workspace
    } do
      parent = self()
      handler = "apps-count-#{System.unique_integer()}"

      :telemetry.attach(
        handler,
        [:dwarpal, :test_repo, :query],
        fn _, _, _, _ -> if self() == parent, do: send(parent, :query) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      {:ok, _} = Workspaces.load_scope(owner, workspace.slug)
      assert_received :query
      assert_received :query
      refute_received :query

      put_config(apps: [])
      Dwarpal.Config.load!(Keyword.put(Dwarpal.Config.get(), :apps, []))
      {:ok, _} = Workspaces.load_scope(owner, workspace.slug)
      assert_received :query
      refute_received :query
    end

    test "needs a scope with a workspace" do
      assert_raise Dwarpal.MissingScopeError, fn -> Apps.enable(Scope.new(), :gst) end
    end
  end

  describe "who can switch" do
    test "needs apps:manage", %{workspace: workspace} do
      member = add(workspace, ["member"])
      scope = workspace_scope(member, workspace)

      assert {:error, :forbidden} = Apps.enable(scope, :quotes)
      assert {:error, :forbidden} = Apps.disable(scope, :gst)
      assert Apps.enabled?(workspace_scope(member, workspace), :gst)
    end

    test "an admin can, since the default admin role holds it", %{workspace: workspace} do
      put_config(roles: [admin: ["apps:manage"]])
      admin = add(workspace, ["admin"])
      assert {:ok, _} = Apps.enable(workspace_scope(admin, workspace), :quotes)
    end

    test "a stale scope cannot switch once the user was demoted", %{
      workspace: workspace,
      scope: owner_scope
    } do
      put_config(roles: [admin: ["apps:manage"]])
      admin = add(workspace, ["admin"])
      stale = workspace_scope(admin, workspace)
      {:ok, _} = Dwarpal.Members.change_roles(owner_scope, admin.id, ["member"])

      assert {:error, :forbidden} = Apps.enable(stale, :quotes)
    end

    test "someone who left cannot", %{workspace: workspace} do
      member = add(workspace, ["member"])
      scope = workspace_scope(member, workspace)
      {:ok, _} = Dwarpal.Members.leave(scope)

      assert {:error, :forbidden} = Apps.enable(scope, :quotes)
    end

    test "a job scope with no user cannot", %{workspace: workspace} do
      job = Scope.new(workspace: workspace, permissions: :all)
      assert {:error, :forbidden} = Apps.enable(job, :quotes)
    end
  end

  describe "permissions follow the app" do
    test "an app's permissions count only while the app is on", %{
      workspace: workspace,
      owner: owner,
      scope: scope
    } do
      member = add(workspace, ["member"])
      member_scope = workspace_scope(member, workspace)

      assert Dwarpal.can?(member_scope, "invoice:create")
      assert Dwarpal.can?(member_scope, "settings:edit")
      refute Dwarpal.can?(member_scope, "quote:create")

      {:ok, _} = Apps.disable(scope, :gst)
      {:ok, _} = Apps.enable(scope, :quotes)

      member_scope = workspace_scope(member, workspace)
      refute Dwarpal.can?(member_scope, "invoice:create")
      refute Dwarpal.can?(member_scope, "invoice:read")
      assert Dwarpal.can?(member_scope, "quote:create")
      # Not owned by an app, so not affected.
      assert Dwarpal.can?(member_scope, "settings:edit")

      # The owner holds every permission, but not those of an app that is off.
      owner_scope = workspace_scope(owner, workspace)
      refute Dwarpal.can?(owner_scope, "invoice:create")
      assert Dwarpal.can?(owner_scope, "quote:create")
      assert Dwarpal.can?(owner_scope, "anything:else")
    end

    test "authorize! raises for a permission of an app that is off", %{scope: scope} do
      {:ok, _} = Apps.disable(scope, :gst)
      fresh = %{scope | apps: Apps.load_enabled(scope.workspace.id)}

      assert_raise Dwarpal.ForbiddenError, fn -> Dwarpal.authorize!(fresh, "invoice:create") end
    end

    test "Scope.new takes the default apps, or the ones given" do
      assert Scope.new().apps == MapSet.new(["gst", "notes"])
      assert Scope.new(apps: [:quotes]).apps == MapSet.new(["quotes"])
      assert Scope.new(apps: :all).apps == :all
    end

    test "a scope with all apps passes every app permission" do
      scope = Scope.new(workspace: %{id: 1}, permissions: ["quote:create"], apps: :all)
      assert Dwarpal.can?(scope, "quote:create")
    end
  end

  describe "guards" do
    test "require!/2 passes for an app that is on and names the app when off", %{scope: scope} do
      assert :ok = Apps.require!(scope, :gst)

      error = assert_raise NotEnabledError, fn -> Apps.require!(scope, :quotes) end
      assert error.app == "quotes"
      assert error.name == "Quotes"
      assert Exception.message(error) =~ "Quotes app is not enabled"
      assert Plug.Exception.status(error) == 403
    end

    test "require!/2 raises ArgumentError for an app that is not declared", %{scope: scope} do
      assert_raise ArgumentError, ~r/unknown app :nope/, fn -> Apps.require!(scope, :nope) end
    end

    test "require!/2 is off outside a workspace" do
      assert_raise NotEnabledError, fn -> Apps.require!(Scope.new(), :gst) end
    end

    test "the plug lets a request through, or gives the not-enabled error", %{
      owner: owner,
      workspace: workspace,
      scope: scope
    } do
      conn = fn ->
        Plug.Test.conn(:get, "/w/apps-co")
        |> Plug.Test.init_test_session(%{})
        |> Map.put(:path_params, %{"slug" => "apps-co"})
        |> Map.update!(:assigns, &Map.put(&1, :current_scope, Scope.for_user(owner)))
        |> Plugs.fetch_current_workspace([])
      end

      refute conn.() |> Plugs.require_app(:gst) |> Map.fetch!(:halted)
      assert_raise NotEnabledError, fn -> Plugs.require_app(conn.(), :quotes) end

      {:ok, _} = Apps.disable(scope, :gst)
      assert_raise NotEnabledError, fn -> Plugs.require_app(conn.(), "gst") end
      _ = workspace
    end

    test "the plug sends a visitor to sign in" do
      conn =
        Plug.Test.conn(:get, "/w/apps-co")
        |> Plug.Test.init_test_session(%{})
        |> Phoenix.Controller.fetch_flash([])
        |> Plugs.require_app(:gst)

      assert conn.halted
      assert Plug.Conn.get_resp_header(conn, "location") == ["/users/log-in"]
    end

    defp socket_for(user, workspace),
      do:
        %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, flash: %{}}}
        |> assign(:current_scope, workspace_scope(user, workspace))

    test "the hook continues for an app that is on and remembers the guard", %{
      owner: owner,
      workspace: workspace
    } do
      assert {:cont, socket} =
               LiveHooks.on_mount({:require_app, :gst}, %{}, %{}, socket_for(owner, workspace))

      assert socket.assigns.dwarpal_guards == [{:app, :gst}]
    end

    test "the hook raises for an app that is off", %{owner: owner, workspace: workspace} do
      assert_raise NotEnabledError, fn ->
        LiveHooks.on_mount({:require_app, :quotes}, %{}, %{}, socket_for(owner, workspace))
      end
    end

    test "the hook sends a visitor to sign in" do
      socket =
        assign(
          %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, flash: %{}}},
          :current_scope,
          Scope.new()
        )

      assert {:halt, socket} = LiveHooks.on_mount({:require_app, :gst}, %{}, %{}, socket)
      assert {:redirect, %{to: "/users/log-in"}} = socket.redirected
    end
  end

  describe "open pages" do
    setup %{owner: owner} do
      put_config(pubsub: Dwarpal.TestPubSub)

      socket = %Phoenix.LiveView.Socket{
        transport_pid: self(),
        private: %{live_temp: %{}, lifecycle: %Lifecycle{}},
        assigns: %{__changed__: %{}, flash: %{}, current_scope: Scope.for_user(owner)}
      }

      {:cont, socket} =
        LiveHooks.on_mount(:require_workspace, %{"slug" => "apps-co"}, %{}, socket)

      {:cont, socket} = LiveHooks.on_mount({:require_app, :gst}, %{}, %{}, socket)
      %{socket: socket}
    end

    test "switching an app is announced to the workspace", %{scope: scope, workspace: workspace} do
      Dwarpal.Events.subscribe(workspace.id)
      {:ok, _} = Apps.enable(scope, :quotes)

      assert_received {:dwarpal, :apps_changed, %{workspace_id: id, app: "quotes", enabled: true}}
      assert id == workspace.id
    end

    test "an app that stays on just reloads the scope", %{
      scope: scope,
      workspace: workspace,
      socket: socket
    } do
      {:ok, _} = Apps.enable(scope, :quotes)

      message =
        {:dwarpal, :apps_changed, %{workspace_id: workspace.id, app: "quotes", enabled: true}}

      assert {:halt, socket} = Lifecycle.handle_info(message, socket)
      assert Apps.enabled?(socket.assigns.current_scope, :quotes)
      assert is_nil(socket.redirected)
      assert socket.assigns.current_scope.user.id == scope.user.id
    end

    test "the page of an app that was switched off is left", %{
      scope: scope,
      workspace: workspace,
      socket: socket
    } do
      {:ok, _} = Apps.disable(scope, :gst)

      message =
        {:dwarpal, :apps_changed, %{workspace_id: workspace.id, app: "gst", enabled: false}}

      assert {:halt, socket} = Lifecycle.handle_info(message, socket)
      refute Apps.enabled?(socket.assigns.current_scope, :gst)
      assert {:live, :redirect, %{to: "/w/apps-co"}} = socket.redirected
      assert Phoenix.Flash.get(socket.assigns.flash, :error) =~ "switched off"
    end

    test "another workspace's change is ignored", %{socket: socket} do
      message =
        {:dwarpal, :apps_changed,
         %{workspace_id: Ecto.UUID.generate(), app: "gst", enabled: false}}

      assert {:cont, ^socket} = Lifecycle.handle_info(message, socket)
    end
  end

  describe "template helper" do
    import Phoenix.Component
    import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

    defp render_app(scope, app) do
      assigns = %{scope: scope, app: app}

      rendered_to_string(~H"""
      <Dwarpal.Components.app_enabled scope={@scope} app={@app}>
        shown
        <:otherwise>hidden</:otherwise>
      </Dwarpal.Components.app_enabled>
      """)
    end

    test "shows content for an app that is on", %{scope: scope} do
      assert render_app(scope, "gst") =~ "shown"
      assert render_app(scope, "quotes") =~ "hidden"
      assert render_app(scope, "nope") =~ "hidden"
      assert render_app(Scope.new(), "gst") =~ "hidden"
    end
  end

  describe "under row-level security" do
    setup do
      put_config(rls: [enabled: true])
      :ok
    end

    defp as_app_role, do: TestRepo.query!("SET LOCAL ROLE #{Dwarpal.Migration.app_role()}")

    test "switching and loading work as the app role", %{
      owner: owner,
      workspace: workspace,
      scope: scope
    } do
      as_app_role()

      assert {:ok, _} = Apps.disable(scope, :gst)
      assert {:ok, _} = Apps.enable(scope, :quotes)
      assert {:ok, [%{enabled?: false}, %{enabled?: true}, _]} = {:ok, Apps.list(scope)}

      assert {:ok, fresh} = Workspaces.load_scope(owner, workspace.slug)
      refute Apps.enabled?(fresh, :gst)
      assert Apps.enabled?(fresh, :quotes)
    end

    test "choices are hidden from another workspace and from plain queries", %{
      owner: owner,
      scope: scope,
      workspace: workspace
    } do
      {:ok, _} = Apps.disable(scope, :gst)
      other = workspace_fixture(owner, %{slug: "other-rls"})
      as_app_role()

      assert TestRepo.all(WorkspaceApp) == []
      assert {:ok, [_]} = Tenant.transaction(workspace.id, fn -> TestRepo.all(WorkspaceApp) end)
      assert {:ok, []} = Tenant.transaction(other.id, fn -> TestRepo.all(WorkspaceApp) end)
    end

    test "a workspace cannot write a choice for another", %{owner: owner, workspace: workspace} do
      other = workspace_fixture(owner, %{slug: "other-write"})
      as_app_role()

      assert_raise Postgrex.Error, ~r/row-level security/, fn ->
        Tenant.transaction(workspace.id, fn ->
          TestRepo.insert!(%WorkspaceApp{workspace_id: other.id, app: "gst", enabled: false})
        end)
      end
    end

    test "a handled constraint error rolls the tenant transaction back instead of crashing", %{
      workspace: workspace
    } do
      row = %{
        id: Ecto.UUID.bingenerate(),
        workspace_id: Ecto.UUID.dump!(workspace.id),
        app: "gst",
        enabled: true,
        inserted_at: ~U[2026-01-01 00:00:00Z],
        updated_at: ~U[2026-01-01 00:00:00Z]
      }

      TestRepo.insert_all("dwarpal_workspace_apps", [row])

      # The duplicate aborts the Postgres transaction, so it ends rolled back.
      # Before the fix, Tenant's own cleanup query raised here.
      assert {:error, :rollback} =
               Tenant.transaction(workspace.id, fn ->
                 try do
                   TestRepo.insert_all("dwarpal_workspace_apps", [
                     %{row | id: Ecto.UUID.bingenerate()}
                   ])
                 rescue
                   Postgrex.Error -> :handled
                 end
               end)
    end

    test "a job sees the apps of its workspace", %{scope: scope, workspace: workspace} do
      {:ok, _} = Apps.disable(scope, :gst)
      as_app_role()

      assert :ok =
               Dwarpal.TestWorker.perform(%Oban.Job{
                 args: %{"workspace_id" => workspace.id, "action" => "apps"}
               })

      assert_received {:job_apps, apps}
      assert apps == MapSet.new(["notes"])
    end
  end
end
