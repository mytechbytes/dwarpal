defmodule @@WEB_MODULE@@.WorkspaceLive.Audit do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Audit
  alias Dwarpal.Members
  alias Dwarpal.Workspaces

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-4xl space-y-6">
        <.header>
          {gettext("Audit log")}
          <:subtitle>{gettext("Security events in this workspace.")}</:subtitle>
          <:actions>
            <.link href={@export_url} class="btn btn-soft" id="audit_export_link">
              {gettext("Download CSV")}
            </.link>
          </:actions>
        </.header>

        <.form for={@form} id="audit_filter_form" phx-change="filter" phx-submit="filter">
          <div class="grid grid-cols-1 gap-3 sm:grid-cols-4">
            <.input
              field={@form[:action]}
              type="text"
              label={gettext("Action")}
              phx-debounce="300"
            />
            <.input field={@form[:actor]} type="select" label={gettext("Actor")} options={@actors} />
            <.input field={@form[:since]} type="date" label={gettext("From")} />
            <.input field={@form[:until]} type="date" label={gettext("To")} />
          </div>
        </.form>

        <div :if={@events == []} class="text-sm text-base-content/60" id="no_events">
          {gettext("No events match.")}
        </div>

        <table :if={@events != []} class="table" id="audit_events">
          <thead>
            <tr>
              <th>{gettext("Time")}</th>
              <th>{gettext("Action")}</th>
              <th>{gettext("Actor")}</th>
              <th>{gettext("Details")}</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={event <- @events} id={"event_#{event.id}"}>
              <td class="whitespace-nowrap text-sm">
                {Calendar.strftime(event.inserted_at, "%Y-%m-%d %H:%M:%S UTC")}
              </td>
              <td class="font-mono text-sm">{event.action}</td>
              <td class="text-sm">{actor_email(event)}</td>
              <td class="text-xs text-base-content/70">{details(event)}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </Layouts.app>
    """
  end

  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "audit:read"}})

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    actors =
      [{gettext("Any actor"), ""}] ++
        Enum.map(Members.list(scope), &{&1.user.email, &1.user_id})

    {:ok,
     socket
     |> assign(actors: actors)
     |> apply_filters(%{})}
  end

  def handle_event("filter", params, socket) do
    {:noreply, apply_filters(socket, params)}
  end

  defp apply_filters(socket, params) do
    scope = socket.assigns.current_scope
    params = Map.take(params, ["action", "actor", "since", "until"])

    socket
    |> assign(form: to_form(params))
    |> assign(events: Audit.list(scope, filters(params)))
    |> assign(export_url: export_url(scope, params))
  end

  @doc """
  Turns the filter query params (`"action"`, `"actor"`, `"since"`, `"until"`)
  into options for `Dwarpal.Audit.list/2` and `export_csv/2`. Shared by the
  viewer and the CSV download controller so both read the log the same way.
  """
  def filters(params) do
    [
      action: blank_to_nil(params["action"]),
      actor: blank_to_nil(params["actor"]),
      since: date_bound(params["since"], ~T[00:00:00]),
      until: date_bound(params["until"], ~T[23:59:59])
    ]
  end

  defp export_url(scope, params) do
    query =
      params
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)
      |> URI.encode_query()

    path = Workspaces.path(scope.workspace, "/audit/export.csv")
    if query == "", do: path, else: path <> "?" <> query
  end

  defp actor_email(%{actor: %Dwarpal.Accounts.User{email: email}}), do: email
  defp actor_email(_), do: "—"

  defp details(%{metadata: map}) when map == %{} or is_nil(map), do: ""
  defp details(%{metadata: map}), do: Jason.encode!(map)

  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value

  defp date_bound(value, _time) when value in [nil, ""], do: nil

  defp date_bound(value, time) do
    case Date.from_iso8601(value) do
      {:ok, date} -> DateTime.new!(date, time, "Etc/UTC")
      _ -> nil
    end
  end
end
