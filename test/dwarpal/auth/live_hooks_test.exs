defmodule Dwarpal.Auth.LiveHooksTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Scope}
  alias Dwarpal.Auth.LiveHooks

  defp socket, do: %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, flash: %{}}}

  defp session_for(user), do: %{"user_token" => Accounts.generate_user_session_token(user)}

  describe ":mount_current_scope" do
    test "assigns the signed-in scope" do
      user = user_fixture()

      assert {:cont, socket} =
               LiveHooks.on_mount(:mount_current_scope, %{}, session_for(user), socket())

      assert socket.assigns.current_scope.user.id == user.id
    end

    test "assigns an anonymous scope without a token" do
      assert {:cont, socket} = LiveHooks.on_mount(:mount_current_scope, %{}, %{}, socket())
      refute Scope.signed_in?(socket.assigns.current_scope)
    end

    test "assigns an anonymous scope for an unknown token" do
      session = %{"user_token" => :crypto.strong_rand_bytes(32)}
      assert {:cont, socket} = LiveHooks.on_mount(:mount_current_scope, %{}, session, socket())
      refute Scope.signed_in?(socket.assigns.current_scope)
    end

    test "keeps a scope that is already assigned" do
      existing = Scope.new(user: :someone)
      socket = Phoenix.Component.assign(socket(), :current_scope, existing)

      assert {:cont, socket} = LiveHooks.on_mount(:mount_current_scope, %{}, %{}, socket)
      assert socket.assigns.current_scope == existing
    end
  end

  describe ":require_authenticated" do
    test "continues for a signed-in user" do
      session = session_for(user_fixture())
      assert {:cont, socket} = LiveHooks.on_mount(:require_authenticated, %{}, session, socket())
      assert Scope.signed_in?(socket.assigns.current_scope)
    end

    test "halts and redirects a visitor to sign in" do
      assert {:halt, socket} = LiveHooks.on_mount(:require_authenticated, %{}, %{}, socket())
      assert {:redirect, %{to: "/users/log-in"}} = socket.redirected
      assert Phoenix.Flash.get(socket.assigns.flash, :error) =~ "must log in"
    end
  end

  describe ":redirect_if_authenticated" do
    test "halts and redirects a signed-in user" do
      session = session_for(user_fixture())

      assert {:halt, socket} =
               LiveHooks.on_mount(:redirect_if_authenticated, %{}, session, socket())

      assert {:redirect, %{to: "/"}} = socket.redirected
    end

    test "continues for a visitor" do
      assert {:cont, _socket} = LiveHooks.on_mount(:redirect_if_authenticated, %{}, %{}, socket())
    end
  end

  describe ":require_workspace" do
    setup do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "hook-co"})
      scope = Scope.for_user(owner)
      socket = Phoenix.Component.assign(socket(), :current_scope, scope)
      %{owner: owner, workspace: workspace, socket: socket}
    end

    test "loads the workspace scope for a member", %{socket: socket, workspace: workspace} do
      assert {:cont, socket} =
               LiveHooks.on_mount(:require_workspace, %{"slug" => "hook-co"}, %{}, socket)

      scope = socket.assigns.current_scope
      assert scope.workspace.id == workspace.id
      assert scope.permissions == :all
      assert scope.user.last_workspace_id == workspace.id
    end

    test "keeps a scope the plug already loaded for this workspace", %{
      owner: owner,
      workspace: workspace
    } do
      scope = workspace_scope(owner, workspace)
      socket = Phoenix.Component.assign(socket(), :current_scope, scope)

      assert {:cont, socket} =
               LiveHooks.on_mount(:require_workspace, %{"slug" => "hook-co"}, %{}, socket)

      assert socket.assigns.current_scope == scope
    end

    test "a non-member gets a 404", %{socket: socket} do
      outsider = Scope.for_user(confirmed_user_fixture())
      socket = Phoenix.Component.assign(socket, :current_scope, outsider)

      assert_raise Dwarpal.Workspaces.NotFoundError, fn ->
        LiveHooks.on_mount(:require_workspace, %{"slug" => "hook-co"}, %{}, socket)
      end
    end

    test "a missing slug is a 404", %{socket: socket} do
      for params <- [%{}, :not_mounted_at_router] do
        assert_raise Dwarpal.Workspaces.NotFoundError, fn ->
          LiveHooks.on_mount(:require_workspace, params, %{}, socket)
        end
      end
    end

    test "an old slug redirects to the current one", %{
      owner: owner,
      workspace: workspace,
      socket: socket
    } do
      {:ok, _} =
        Dwarpal.Workspaces.update_workspace(workspace_scope(owner, workspace), %{slug: "hook-new"})

      assert {:halt, socket} =
               LiveHooks.on_mount(:require_workspace, %{"slug" => "hook-co"}, %{}, socket)

      assert {:redirect, %{to: "/w/hook-new"}} = socket.redirected
    end

    test "a visitor is sent to sign in" do
      assert {:halt, socket} =
               LiveHooks.on_mount(:require_workspace, %{"slug" => "hook-co"}, %{}, socket())

      assert {:redirect, %{to: "/users/log-in"}} = socket.redirected
    end
  end

  describe "permission guards" do
    setup do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "guard-co"})
      admin = confirmed_user_fixture()
      membership_fixture(workspace, admin, ["admin"])
      viewer = confirmed_user_fixture()
      membership_fixture(workspace, viewer, ["viewer"])
      %{workspace: workspace, admin: admin, viewer: viewer}
    end

    defp socket_for(user, workspace),
      do: Phoenix.Component.assign(socket(), :current_scope, workspace_scope(user, workspace))

    test ":require_permission lets through a user who has it and remembers the guard", %{
      admin: admin,
      workspace: workspace
    } do
      socket = socket_for(admin, workspace)

      assert {:cont, socket} =
               LiveHooks.on_mount({:require_permission, "settings:edit"}, %{}, %{}, socket)

      assert socket.assigns.dwarpal_guards == [{:workspace, "settings:edit"}]

      assert {:cont, socket} =
               LiveHooks.on_mount({:require_permission, "apps:manage"}, %{}, %{}, socket)

      assert length(socket.assigns.dwarpal_guards) == 2
    end

    test ":require_permission gives a 403 to a user who lacks it", %{
      viewer: viewer,
      workspace: workspace
    } do
      assert_raise Dwarpal.ForbiddenError, fn ->
        LiveHooks.on_mount(
          {:require_permission, "settings:edit"},
          %{},
          %{},
          socket_for(viewer, workspace)
        )
      end
    end

    test ":require_permission sends a visitor to sign in" do
      assert {:halt, socket} =
               LiveHooks.on_mount({:require_permission, "settings:edit"}, %{}, %{}, socket())

      assert {:redirect, %{to: "/users/log-in"}} = socket.redirected
    end

    test ":require_platform_permission checks platform roles", %{
      viewer: viewer,
      workspace: workspace
    } do
      assert_raise Dwarpal.ForbiddenError, fn ->
        LiveHooks.on_mount(
          {:require_platform_permission, "platform_users:read"},
          %{},
          %{},
          socket_for(viewer, workspace)
        )
      end

      {:ok, support} = Dwarpal.Platform.grant(viewer, "support")

      assert {:cont, socket} =
               LiveHooks.on_mount(
                 {:require_platform_permission, "platform_users:read"},
                 %{},
                 %{},
                 socket_for(support, workspace)
               )

      assert socket.assigns.dwarpal_guards == [{:platform, "platform_users:read"}]

      assert {:halt, _} =
               LiveHooks.on_mount(
                 {:require_platform_permission, "platform_users:read"},
                 %{},
                 %{},
                 socket()
               )
    end

    test "the platform guard needs no workspace, and the workspace guards refuse without one",
         %{viewer: viewer} do
      {:ok, admin} = Dwarpal.Platform.grant(viewer, "platform_admin")

      socket = fn user ->
        socket() |> Phoenix.Component.assign(:current_scope, Dwarpal.Scope.for_user(user))
      end

      assert {:cont, _} =
               LiveHooks.on_mount(
                 {:require_platform_permission, "platform_audit:read"},
                 %{},
                 %{},
                 socket.(admin)
               )

      assert_raise Dwarpal.ForbiddenError, fn ->
        LiveHooks.on_mount({:require_permission, "settings:edit"}, %{}, %{}, socket.(admin))
      end

      assert_raise Dwarpal.Workspaces.NotFoundError, fn ->
        LiveHooks.on_mount(:require_workspace, %{}, %{}, socket.(admin))
      end
    end
  end
end
