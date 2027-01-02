defmodule @@WEB_MODULE@@.ImpersonationController do
  @moduledoc """
  Starting and leaving an impersonation (AD-03).

  A platform operator with `platform_users:impersonate` posts to `create` to
  view the app as another user, and the impersonation banner's "Stop" button
  sends a `DELETE` to `delete` to leave it. The real work is in
  `Dwarpal.Impersonation` and the `Dwarpal.Auth` helpers; this controller only
  gates the start, maps the outcomes to flash messages, and redirects.

  There is no screen that lists users to impersonate yet; a platform admin
  console (AD-02) will link here. Until then the start route is reached from
  your own console or a link you add.
  """
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Accounts, Auth, Impersonation}

  import Dwarpal.Reauth, only: [require_recent_auth: 2]
  import Dwarpal.Workspaces.Plugs, only: [require_platform_two_factor: 2]

  plug(:require_platform_two_factor when action == :create)
  plug(:require_recent_auth, [builtin: true] when action == :create)

  def create(conn, %{"user_id" => user_id}) do
    scope = conn.assigns.current_scope
    Dwarpal.platform_authorize!(scope, Impersonation.permission())

    with :ok <- Impersonation.ensure_enabled(),
         %Accounts.User{} = target <- Accounts.get_user(user_id),
         :ok <- Impersonation.ensure_allowed(scope, target) do
      conn
      |> Auth.impersonate(target)
      |> put_flash(
        :info,
        "You are now viewing the app as #{Dwarpal.Accounts.User.label(target)}."
      )
      |> redirect(to: Dwarpal.Config.get([:auth, :signed_in_path]))
    else
      {:error, :disabled} ->
        conn
        |> put_flash(:error, "Impersonation is turned off.")
        |> redirect(to: ~p"/")

      {:error, :self} ->
        conn
        |> put_flash(:error, "You cannot impersonate yourself.")
        |> redirect(to: ~p"/")

      {:error, :forbidden_target} ->
        conn
        |> put_flash(:error, "You cannot impersonate another platform operator.")
        |> redirect(to: ~p"/")

      _ ->
        conn
        |> put_flash(:error, "That user could not be found.")
        |> redirect(to: ~p"/")
    end
  end

  def delete(conn, _params) do
    conn
    |> Auth.stop_impersonating()
    |> put_flash(:info, "You are back to your own account.")
    |> redirect(to: Dwarpal.Config.get([:auth, :signed_in_path]))
  end
end
