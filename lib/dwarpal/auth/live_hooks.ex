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
    * `:require_workspace` - for routes under `/w/:slug`. Needs a signed-in
      user (use it after `:require_authenticated`). Replaces `:current_scope`
      with one that has the workspace, membership and permissions. A workspace
      that does not exist, or that the user does not belong to, gives a 404.
  """

  import Phoenix.Component
  import Phoenix.LiveView

  alias Dwarpal.{Accounts, Scope, Workspaces}
  alias Dwarpal.Workspaces.NotFoundError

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

  def on_mount(:require_workspace, params, _session, socket) do
    scope = socket.assigns[:current_scope] || Scope.new()
    slug = is_map(params) && params["slug"]

    cond do
      not Scope.signed_in?(scope) ->
        {:halt, redirect(socket, to: Dwarpal.Config.get([:auth, :sign_in_path]))}

      not is_binary(slug) ->
        raise NotFoundError

      # The plug already loaded this workspace for the first, dead render.
      scope.workspace && scope.workspace.slug == slug ->
        {:cont, socket}

      true ->
        load_workspace(socket, scope.user, slug)
    end
  end

  defp load_workspace(socket, user, slug) do
    case Workspaces.load_scope(user, slug) do
      {:ok, %Scope{} = scope} ->
        user = Workspaces.touch_last_used(user, scope.workspace)
        {:cont, assign(socket, :current_scope, %{scope | user: user})}

      {:redirect, new_slug} ->
        {:halt, redirect(socket, to: Workspaces.path(new_slug))}

      :error ->
        raise NotFoundError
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
