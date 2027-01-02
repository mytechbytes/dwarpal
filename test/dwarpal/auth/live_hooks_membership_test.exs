defmodule Dwarpal.Auth.LiveHooksMembershipTest do
  # Turns on PubSub through global config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Events, Members, Scope}
  alias Dwarpal.Auth.LiveHooks
  alias Phoenix.LiveView.Lifecycle

  # A connected socket, as a LiveView process has once the page is open.
  defp connected_socket(user) do
    %Phoenix.LiveView.Socket{
      transport_pid: self(),
      private: %{live_temp: %{}, lifecycle: %Phoenix.LiveView.Lifecycle{}},
      assigns: %{
        __changed__: %{},
        flash: %{},
        current_scope: Scope.for_user(user)
      }
    }
  end

  setup do
    put_config(pubsub: Dwarpal.TestPubSub)

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "live-co"})
    admin = confirmed_user_fixture()
    membership_fixture(workspace, admin, ["admin"])

    {:cont, socket} =
      LiveHooks.on_mount(:require_workspace, %{"slug" => "live-co"}, %{}, connected_socket(admin))

    {:cont, socket} =
      LiveHooks.on_mount({:require_permission, "settings:edit"}, %{}, %{}, socket)

    %{owner: owner, admin: admin, workspace: workspace, socket: socket}
  end

  defp deliver(socket, user, workspace, change) do
    message =
      {:dwarpal, :membership_changed,
       %{user_id: user.id, workspace_id: workspace.id, change: change}}

    Lifecycle.handle_info(message, socket)
  end

  test "the page listens to the workspace's membership events", %{workspace: workspace} do
    Events.membership_changed(workspace.id, Ecto.UUID.generate(), :roles)
    assert_received {:dwarpal, :membership_changed, _}
  end

  test "a role change that keeps access reloads the scope", %{
    owner: owner,
    admin: admin,
    workspace: workspace,
    socket: socket
  } do
    {:ok, _} =
      Members.change_roles(workspace_scope(owner, workspace), admin.id, ["admin", "viewer"])

    assert {:halt, socket} = deliver(socket, admin, workspace, :roles)
    assert Dwarpal.can?(socket.assigns.current_scope, "settings:edit")
    assert is_nil(socket.redirected)
  end

  test "a demotion below a guard sends the user away", %{
    owner: owner,
    admin: admin,
    workspace: workspace,
    socket: socket
  } do
    assert Dwarpal.can?(socket.assigns.current_scope, "settings:edit")
    {:ok, _} = Members.change_roles(workspace_scope(owner, workspace), admin.id, ["viewer"])

    assert {:halt, socket} = deliver(socket, admin, workspace, :roles)

    refute Dwarpal.can?(socket.assigns.current_scope, "settings:edit")
    assert {:live, :redirect, %{to: "/w/live-co"}} = socket.redirected
    assert socket.assigns.flash["error"] =~ "no longer have access"
  end

  test "a removal sends the user out of the workspace", %{
    owner: owner,
    admin: admin,
    workspace: workspace,
    socket: socket
  } do
    {:ok, _} = Members.remove(workspace_scope(owner, workspace), admin.id)

    for change <- [:removed, :left] do
      assert {:halt, moved} = deliver(socket, admin, workspace, change)
      assert {:live, :redirect, %{to: "/"}} = moved.redirected
      assert moved.assigns.flash["error"] =~ "no longer a member"
    end
  end

  test "a role change after the user was removed also sends them out", %{
    owner: owner,
    admin: admin,
    workspace: workspace,
    socket: socket
  } do
    {:ok, _} = Members.remove(workspace_scope(owner, workspace), admin.id)

    assert {:halt, socket} = deliver(socket, admin, workspace, :roles)
    assert {:live, :redirect, %{to: "/"}} = socket.redirected
  end

  test "events about other users or other messages are left alone", %{
    owner: owner,
    workspace: workspace,
    socket: socket
  } do
    assert {:cont, ^socket} = deliver(socket, owner, workspace, :removed)
    assert {:cont, ^socket} = Lifecycle.handle_info(:something_else, socket)

    other = workspace_fixture()
    other_user = confirmed_user_fixture()
    assert {:cont, ^socket} = deliver(socket, other_user, other, :removed)
  end

  test "a custom role change reloads the scope and stops there", %{
    workspace: workspace,
    socket: socket
  } do
    Events.roles_changed(workspace.id)
    assert_received {:dwarpal, :roles_changed, _} = message

    assert {:halt, socket} = Lifecycle.handle_info(message, socket)
    assert Dwarpal.can?(socket.assigns.current_scope, "settings:edit")
    assert is_nil(socket.redirected)

    other = {:dwarpal, :roles_changed, %{workspace_id: Ecto.UUID.generate()}}
    assert {:cont, ^socket} = Lifecycle.handle_info(other, socket)
  end

  test "a reload keeps what was set on the scope at mount", %{
    admin: admin,
    workspace: workspace,
    socket: socket
  } do
    operator = confirmed_user_fixture()
    scope = socket.assigns.current_scope
    scope = %{scope | impersonator: operator, features_revision: 2}
    socket = put_in(socket.assigns.current_scope, scope)

    messages = [
      {:dwarpal, :membership_changed,
       %{user_id: admin.id, workspace_id: workspace.id, change: :roles}},
      {:dwarpal, :apps_changed, %{workspace_id: workspace.id}},
      {:dwarpal, :roles_changed, %{workspace_id: workspace.id}}
    ]

    for message <- messages do
      assert {:halt, reloaded} = Lifecycle.handle_info(message, socket)
      assert Scope.impersonating?(reloaded.assigns.current_scope)
      assert reloaded.assigns.current_scope.impersonator == operator
      assert reloaded.assigns.current_scope.features_revision == 2
    end
  end

  test "without pubsub the page does not listen", %{admin: admin} do
    config = Dwarpal.Config.get()
    Dwarpal.Config.load!(Keyword.delete(config, :pubsub))

    {:cont, socket} =
      LiveHooks.on_mount(:require_workspace, %{"slug" => "live-co"}, %{}, connected_socket(admin))

    assert {:cont, ^socket} =
             deliver(
               socket,
               admin,
               %{id: socket.assigns.current_scope.workspace.id},
               :removed
             )
  end

  test "a page that is not connected does not listen", %{admin: admin} do
    socket = %{connected_socket(admin) | transport_pid: nil}
    {:cont, socket} = LiveHooks.on_mount(:require_workspace, %{"slug" => "live-co"}, %{}, socket)

    assert {:cont, ^socket} =
             deliver(socket, admin, socket.assigns.current_scope.workspace, :removed)
  end
end
