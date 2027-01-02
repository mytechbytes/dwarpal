defmodule @@WEB_MODULE@@.AuditController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.Audit

  # Audit log CSV export (AU-02): a file download, so a plain controller route
  # rather than a LiveView. The same filters the viewer uses arrive as query
  # params. `export_csv/2` checks the `audit:read` permission.
  def export(conn, params) do
    scope = conn.assigns.current_scope

    csv =
      Audit.export_csv(
        scope,
        @@WEB_MODULE@@.WorkspaceLive.Audit.filters(params, Dwarpal.TimeZones.for_scope(scope))
      )

    Dwarpal.DataTransfer.audit(scope, "data.exported", "audit", %{format: "csv"})

    conn
    |> put_resp_content_type("text/csv")
    |> put_resp_header(
      "content-disposition",
      ~s(attachment; filename="audit-#{scope.workspace.slug}.csv")
    )
    |> send_resp(200, csv)
  end
end
