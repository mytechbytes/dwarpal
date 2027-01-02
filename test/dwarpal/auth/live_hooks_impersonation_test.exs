defmodule Dwarpal.Auth.LiveHooksImpersonationTest do
  # async: false - sets the global impersonation config (ttl).
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Impersonation, Scope}
  alias Dwarpal.Auth.LiveHooks
  alias Phoenix.LiveView.Lifecycle

  setup do
    put_config(impersonation: [enabled: true, ttl_seconds: 1])

    {:ok, operator} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    target = confirmed_user_fixture()

    session = %{
      "user_token" => Accounts.generate_user_session_token(operator),
      Impersonation.session_key() => Impersonation.overlay(operator, target)
    }

    %{operator: operator, target: target, session: session}
  end

  defp socket(attrs \\ []) do
    struct!(
      %Phoenix.LiveView.Socket{
        transport_pid: self(),
        private: %{live_temp: %{}, lifecycle: %Lifecycle{}},
        assigns: %{__changed__: %{}, flash: %{}}
      },
      attrs
    )
  end

  defp mount(hook, session, socket) do
    {:cont, socket} = LiveHooks.on_mount(hook, %{}, session, socket)
    socket
  end

  test "an open page is left when the time viewing as someone runs out", %{
    target: target,
    session: session
  } do
    socket = mount(:mount_current_scope, session, socket())
    # Two hooks of one live session both mount the scope.
    socket = mount(:require_authenticated, session, socket)

    assert socket.assigns.current_scope.user.id == target.id
    assert {:cont, ^socket} = Lifecycle.handle_event("save", %{}, socket)
    assert {:cont, ^socket} = Lifecycle.handle_info(:something_else, socket)

    assert_receive {:dwarpal, :impersonation_expired} = message, 2_000
    refute_receive {:dwarpal, :impersonation_expired}, 100

    for result <- [
          Lifecycle.handle_info(message, socket),
          # An event that got in ahead of the timer is not run either.
          Lifecycle.handle_event("save", %{}, socket)
        ] do
      assert {:halt, left} = result
      assert {:redirect, %{to: "/"}} = left.redirected
      assert left.assigns.flash["error"] =~ "ran out"
    end
  end

  describe "with pubsub" do
    setup %{session: session} do
      put_config(pubsub: Dwarpal.TestPubSub, impersonation: [enabled: true, ttl_seconds: 600])

      overlay = Map.update!(session[Impersonation.session_key()], "expires_at", &(&1 + 600))
      session = Map.put(session, Impersonation.session_key(), overlay)

      %{session: session, socket: mount(:mount_current_scope, session, socket())}
    end

    # The controller's stop, up to the response going out.
    defp stop(session) do
      :get
      |> Plug.Test.conn("/")
      |> Plug.Test.init_test_session(session)
      |> Dwarpal.Auth.stop_impersonating()
      |> Plug.Conn.send_resp(200, "")
    end

    test "stopping the view ends it on the session's other open pages", %{
      session: session,
      socket: socket
    } do
      stop(session)
      assert_receive {:dwarpal, :impersonation_stopped, _} = message

      assert {:halt, stopping} = Lifecycle.handle_info(message, socket)
      # Left a moment later, once the browser has the new session cookie.
      assert is_nil(stopping.redirected)
      assert {:halt, ^stopping} = Lifecycle.handle_event("save", %{}, stopping)

      assert_receive {:dwarpal, :impersonation_over} = over, 2_000
      assert {:halt, left} = Lifecycle.handle_info(over, stopping)
      assert {:redirect, %{to: "/"}} = left.redirected
      assert left.assigns.flash["info"] =~ "no longer viewing"
    end

    test "stopping in another session of the operator changes nothing", %{
      operator: operator,
      session: session,
      socket: socket
    } do
      stop(%{session | "user_token" => Accounts.generate_user_session_token(operator)})
      assert_receive {:dwarpal, :impersonation_stopped, _} = message

      assert {:halt, ^socket} = Lifecycle.handle_info(message, socket)
      assert {:cont, ^socket} = Lifecycle.handle_event("save", %{}, socket)
    end

    test "losing the permission ends the view", %{operator: operator, socket: socket} do
      {:ok, _} = Dwarpal.Platform.revoke(operator, "platform_admin")
      assert_receive {:dwarpal, :platform_roles_changed, _} = message

      assert {:halt, left} = Lifecycle.handle_info(message, socket)
      assert {:redirect, %{to: "/"}} = left.redirected
    end

    test "a role change that keeps the permission leaves the view open", %{
      operator: operator,
      socket: socket
    } do
      {:ok, _} = Dwarpal.Platform.grant(operator, "support")
      assert_receive {:dwarpal, :platform_roles_changed, _} = message

      assert {:halt, ^socket} = Lifecycle.handle_info(message, socket)
    end

    test "turning impersonation off ends the view", %{socket: socket} do
      on_exit(&Dwarpal.Settings.reset/0)
      {:ok, false} = Dwarpal.Settings.put("impersonation.enabled", false)
      assert_receive {:dwarpal, :settings_changed} = message

      assert {:halt, left} = Lifecycle.handle_info(message, socket)
      assert {:redirect, %{to: "/"}} = left.redirected
      assert left.assigns.flash["error"] =~ "turned off"
    end

    test "another setting changing leaves the view open", %{socket: socket} do
      assert {:halt, ^socket} = Lifecycle.handle_info({:dwarpal, :settings_changed}, socket)
    end
  end

  test "a view does not start on a page once impersonation is off", %{
    operator: operator,
    session: session
  } do
    put_config(impersonation: [enabled: false, ttl_seconds: 600])
    socket = mount(:mount_current_scope, session, socket())

    assert socket.assigns.current_scope.user.id == operator.id
    refute Scope.impersonating?(socket.assigns.current_scope)
  end

  test "a page not viewing as anyone has no timer", %{operator: operator, session: session} do
    session = Map.delete(session, Impersonation.session_key())
    socket = mount(:mount_current_scope, session, socket())

    assert socket.assigns.current_scope.user.id == operator.id
    refute Scope.impersonating?(socket.assigns.current_scope)
    refute_receive {:dwarpal, :impersonation_expired}, 1_200
  end

  test "a page that is not connected has no timer", %{session: session} do
    mount(:mount_current_scope, session, socket(transport_pid: nil))

    refute_receive {:dwarpal, :impersonation_expired}, 1_200
  end
end
