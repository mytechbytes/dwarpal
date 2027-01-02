defmodule @@WEB_MODULE@@.ImportDrawer do
  @moduledoc false
  # The Import button of a list, the drawer it opens and the report of what was
  # read. After an import the screen is sent `{:data_imported, list}`.
  #
  #     <.live_component module={ImportDrawer} id="import_roles" list="roles"
  #       scope={@current_scope} path={Workspaces.path(@current_scope.workspace, "/export/roles")} />

  use @@WEB_MODULE@@, :live_component

  alias Dwarpal.{DataImport, DataTransfer, Tabular}

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> assign(open?: false, report: nil, error: nil, department_id: nil)
     |> allow_upload(:file,
       accept: ~w(.csv .xlsx),
       max_entries: 1,
       max_file_size: Tabular.max_file_bytes()
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="inline-block">
      <div :if={DataTransfer.can_import?(@scope, @list)}>
        <button
          type="button"
          id={"#{@id}_button"}
          class={button_class("outline")}
          phx-click="open"
          phx-target={@myself}
        >
          <.icon name="hero-arrow-up-tray" class="size-4" />
          {gettext("Import")}
        </button>

        <.drawer :if={@open?} id={"#{@id}_drawer"} show on_cancel={JS.push("close", target: @myself)}>
          <:title>{gettext("Import")}</:title>
          <p class="mb-4 text-sm text-ink-muted">{hint(@list)}</p>

          <p class="mb-4 text-sm">
            {gettext("Start from an empty file:")}
            <a
              :for={format <- ~w(xlsx csv)}
              id={"#{@id}_template_#{format}"}
              href={"#{@path}?template=1&format=#{format}"}
              download
              class="ml-2 font-semibold text-primary hover:underline"
            >
              .{format}
            </a>
          </p>

          <form
            id={"#{@id}_form"}
            phx-submit="import"
            phx-change="validate"
            phx-target={@myself}
            class="space-y-3"
          >
            <.live_file_input
              upload={@uploads.file}
              aria-label={gettext("File to import")}
              class="block w-full text-sm"
            />
            <p
              :for={message <- upload_errors(@uploads.file)}
              class="text-sm font-semibold text-danger"
            >
              {upload_message(message)}
            </p>
            <%= for entry <- @uploads.file.entries, message <- upload_errors(@uploads.file, entry) do %>
              <p class="text-sm font-semibold text-danger">{upload_message(message)}</p>
            <% end %>
            <.button variant="primary" phx-disable-with={gettext("Importing...")}>
              {gettext("Import file")}
            </.button>
          </form>

          <p :if={@error} role="alert" id={"#{@id}_error"} class="mt-4 text-sm text-danger">
            {@error}
          </p>

          <div :if={@report} id={"#{@id}_report"} class="mt-4 rounded-card border border-line p-3">
            <p class="font-semibold">
              {ngettext("%{count} row added.", "%{count} rows added.", @report.added)}
            </p>
            <ul :if={@report.failed != []} class="mt-1 text-sm text-danger">
              <li :for={row <- @report.failed}>
                {gettext("Line %{line}: %{label}: %{reason}",
                  line: row.line,
                  label: row.label,
                  reason: row.reason
                )}
              </li>
            </ul>
          </div>
        </.drawer>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("open", _params, socket),
    do: {:noreply, assign(socket, open?: true, report: nil, error: nil)}

  def handle_event("close", _params, socket), do: {:noreply, assign(socket, open?: false)}

  def handle_event("validate", _params, socket), do: {:noreply, socket}

  def handle_event("import", _params, socket) do
    results =
      consume_uploaded_entries(socket, :file, fn %{path: path}, entry ->
        format =
          if String.ends_with?(String.downcase(entry.client_name), ".xlsx"),
            do: :xlsx,
            else: :csv

        {:ok, run(socket, format, File.read!(path))}
      end)

    socket =
      case results do
        [] ->
          assign(socket, error: gettext("Choose a file first."), report: nil)

        [{:ok, rows}] ->
          send(self(), {:data_imported, socket.assigns.list})
          assign(socket, report: report(rows), error: nil)

        [{:error, reason}] ->
          assign(socket, error: message(reason), report: nil)
      end

    {:noreply, socket}
  end

  defp run(socket, format, file) do
    %{scope: scope, list: list, department_id: department_id} = socket.assigns

    DataImport.run(scope, list, format, file,
      url_fun: &url(~p"/invitations/#{&1}"),
      department_id: department_id
    )
  end

  defp report(rows) do
    %{
      added: Enum.count(rows, &match?({:ok, _}, &1.result)),
      failed:
        for(
          %{line: line, label: label, result: {:error, reason}} <- rows,
          do: %{line: line, label: label, reason: message(reason)}
        )
    }
  end

  defp hint("members"),
    do:
      gettext(
        "Columns: email, name, roles, sign_in. A row with an email is invited. A row without one, or with sign_in set to no, is added as someone who does not sign in."
      )

  defp hint("invitations"),
    do: gettext("Columns: email, roles. Each row is invited by email.")

  defp hint("departments"),
    do: gettext("Columns: name, code, parent. Put a parent above the departments under it.")

  defp hint("department_members"),
    do:
      gettext(
        "Columns: email, role, primary. The people must already be members, and the roles must exist in this department."
      )

  defp hint("roles"),
    do: gettext("Columns: name, permissions. Separate permissions with a semicolon.")

  defp upload_message(:too_large), do: gettext("The file is too large.")
  defp upload_message(:not_accepted), do: gettext("Choose a .csv or .xlsx file.")
  defp upload_message(:too_many_files), do: gettext("Choose one file.")
  defp upload_message(_), do: gettext("That file could not be uploaded.")

  defp message(:too_large), do: gettext("The file is too large.")
  defp message(:too_many_rows), do: gettext("The file has too many rows.")

  defp message({:too_many_rows, max}),
    do: gettext("Too many rows. The most allowed is %{max}.", max: max)

  defp message(:unreadable), do: gettext("The file could not be read.")
  defp message(:no_rows), do: gettext("Add at least one row.")

  defp message({:missing_columns, names}),
    do: gettext("The file needs these columns: %{columns}.", columns: Enum.join(names, ", "))

  defp message({:rate_limited, seconds}),
    do:
      gettext("You are sending invitations too fast. Try again in %{seconds} seconds.",
        seconds: seconds
      )

  defp message(%Ecto.Changeset{} = changeset) do
    {field, {text, opts}} = hd(changeset.errors)

    text =
      Enum.reduce(opts, text, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", fn _ -> inspect(value) end)
      end)

    "#{field} #{text}"
  end

  defp message(:invalid_email), do: gettext("Enter a valid email address.")
  defp message(:already_member), do: gettext("That person is already in this workspace.")
  defp message(:already_exists), do: gettext("It is already there.")
  defp message(:duplicate), do: gettext("A duplicate of an earlier row.")
  defp message(:roles_required), do: gettext("Pick at least one role.")
  defp message(:unknown_role), do: gettext("Unknown role.")
  defp message(:forbidden), do: gettext("You cannot do that.")
  defp message(:seat_limit), do: gettext("There are no seats left.")

  defp message(:email_taken),
    do: gettext("That email already has an account. Invite them instead.")

  defp message(:unknown_parent), do: gettext("The parent department was not found.")
  defp message(:not_a_member), do: gettext("That person is not in this workspace.")
  defp message(:other_department), do: gettext("This row is for another department.")
  defp message(:role_full), do: gettext("That role is full.")
  defp message(:archived), do: gettext("That department or role is archived.")
  defp message(:reserved), do: gettext("That name belongs to a built-in role.")
  defp message(:beyond_reach), do: gettext("It grants permissions you do not hold.")
  defp message(:disabled), do: gettext("That is switched off.")
  defp message({:delivery_failed, _}), do: gettext("The email could not be sent. Try Resend.")
  defp message(_), do: gettext("That did not work.")
end
