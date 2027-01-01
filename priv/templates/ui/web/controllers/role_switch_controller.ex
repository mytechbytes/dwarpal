defmodule @@WEB_MODULE@@.RoleSwitchController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Members, Workspaces}

  # The top bar's role choice. Back to the workspace's home, since the page the
  # person was on may not be open to the new role.
  def update(conn, %{"role" => role}) do
    scope = conn.assigns.current_scope

    conn =
      case Members.switch_role(scope, role) do
        {:ok, _} ->
          put_flash(conn, :info, gettext("You are now working as %{role}.", role: role))

        {:error, _} ->
          put_flash(conn, :error, gettext("You cannot do that."))
      end

    redirect(conn, to: Workspaces.path(scope.workspace))
  end
end
