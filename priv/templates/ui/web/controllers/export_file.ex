defmodule @@WEB_MODULE@@.ExportFile do
  @moduledoc false
  # Sends a list as a file: the checks and the audit record that the workspace
  # and platform export controllers share.

  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{DataTransfer, Tabular}

  # The most rows one download holds, so a request cannot load without limit.
  @max_rows 10_000

  def max_rows, do: @max_rows

  @doc """
  The list's file in the format the address asks for. `fun` returns
  `{title, headers, rows}` and runs only once the permission has been checked.
  """
  def download(conn, dataset, params, name, fun) do
    scope = conn.assigns.current_scope
    DataTransfer.authorize_export!(scope, dataset)
    format = format!(dataset, params["format"])
    {title, headers, rows} = fun.()
    rows = Enum.take(rows, @max_rows)

    case Tabular.write(format, title, headers, rows) do
      {:ok, binary} ->
        DataTransfer.audit(scope, "data.exported", dataset, %{
          format: Atom.to_string(format),
          rows: length(rows)
        })

        attach(conn, binary, "#{name}.#{format}", format)

      {:error, _reason} ->
        send_resp(conn, 500, gettext("The file could not be made."))
    end
  end

  @doc "An empty file holding only the columns an import reads."
  def template(conn, dataset, params) do
    DataTransfer.authorize_import!(conn.assigns.current_scope, dataset)
    format = if params["format"] == "csv", do: :csv, else: :xlsx
    columns = Dwarpal.DataImport.columns(dataset)
    {:ok, binary} = Tabular.write(format, dataset, columns, [])
    attach(conn, binary, "#{dataset}-template.#{format}", format)
  end

  defp attach(conn, binary, filename, format) do
    conn
    |> put_resp_header("content-type", Tabular.content_type(format))
    |> put_resp_header("content-disposition", ~s(attachment; filename="#{filename}"))
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(200, binary)
  end

  defp format!(dataset, wanted) do
    Enum.find(DataTransfer.formats(dataset), &(Atom.to_string(&1) == wanted)) ||
      raise Dwarpal.Workspaces.NotFoundError
  end
end
