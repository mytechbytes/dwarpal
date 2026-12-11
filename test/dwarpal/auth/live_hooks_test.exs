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
end
