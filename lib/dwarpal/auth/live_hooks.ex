defmodule Dwarpal.Auth.LiveHooks do
  @moduledoc """
  LiveView `on_mount` hooks for authentication.

      live_session :authenticated,
        on_mount: [{Dwarpal.Auth.LiveHooks, :require_authenticated}] do
        live "/settings", SettingsLive
      end

  Hooks:

    * `:mount_current_scope` - assigns `:current_scope`, possibly anonymous.
    * `:require_authenticated` - as above, and redirects signed-out visitors
      to the sign-in page.
    * `:redirect_if_authenticated` - redirects signed-in users to
      `auth.signed_in_path`.
  """

  import Phoenix.Component
  import Phoenix.LiveView

  alias Dwarpal.{Accounts, Scope}

  def on_mount(:mount_current_scope, _params, session, socket) do
    {:cont, mount_current_scope(socket, session)}
  end

  def on_mount(:require_authenticated, _params, session, socket) do
    socket = mount_current_scope(socket, session)

    if Scope.signed_in?(socket.assigns.current_scope) do
      {:cont, socket}
    else
      socket =
        socket
        |> put_flash(:error, "You must log in to access this page.")
        |> redirect(to: Dwarpal.Config.get([:auth, :sign_in_path]))

      {:halt, socket}
    end
  end

  def on_mount(:redirect_if_authenticated, _params, session, socket) do
    socket = mount_current_scope(socket, session)

    if Scope.signed_in?(socket.assigns.current_scope) do
      {:halt, redirect(socket, to: Dwarpal.Config.get([:auth, :signed_in_path]))}
    else
      {:cont, socket}
    end
  end

  defp mount_current_scope(socket, session) do
    assign_new(socket, :current_scope, fn ->
      user =
        with token when is_binary(token) <- session["user_token"] do
          Accounts.get_user_by_session_token(token)
        end

      Scope.for_user(user)
    end)
  end
end
