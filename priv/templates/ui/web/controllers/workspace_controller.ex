defmodule @@WEB_MODULE@@.WorkspaceController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.Workspaces

  # Workspace data export (WS-16): an owner downloads the workspace's data as a
  # JSON file. Gated by the `workspace.export_enabled` setting and the owner
  # check inside `export_workspace/1`.
  def export(conn, _params) do
    scope = conn.assigns.current_scope

    case Workspaces.export_workspace(scope) do
      {:ok, data} ->
        conn
        |> put_resp_content_type("application/json")
        |> put_resp_header(
          "content-disposition",
          ~s(attachment; filename="workspace-#{scope.workspace.slug}-data.json")
        )
        |> send_resp(200, Jason.encode!(data, pretty: true))

      {:error, _reason} ->
        conn
        |> put_flash(:error, gettext("Workspace export is not available."))
        |> redirect(to: Workspaces.path(scope.workspace, "/settings"))
    end
  end
end
