defmodule @@WEB_MODULE@@.WorkspaceLive.Audit do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Audit
  alias Dwarpal.Members
  alias Dwarpal.Workspaces
  alias @@WEB_MODULE@@.ListParams

  @per_page 20
  @keys ~w(action actor since until)

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Audit log")}
          <:subtitle>{gettext("Security events in this workspace.")}</:subtitle>
          <:actions>
            <.link href={@export_url} class={button_class("outline")} id="audit_export_link">
              <.icon name="hero-arrow-down-tray" class="size-4" />
              {gettext("Download CSV")}
            </.link>
          </:actions>
        </.header>

        <div class="flex flex-wrap items-center gap-3">
          <.filter_button drawer="audit_filters_drawer" count={length(@applied)} />
          <span class="flex-1"></span>
          <span class="text-sm text-ink-muted">
            {ngettext("%{count} event", "%{count} events", @info.total)}
          </span>
        </div>

        <div :if={@applied != []} id="applied_filters" class="flex flex-wrap items-center gap-1.5">
          <.filter_chip
            :for={{field, label, value} <- @applied}
            label={label}
            field={field}
            values={[value]}
          />
          <.link
            patch={audit_path(@current_scope, %{})}
            class="ml-1 text-xs font-semibold text-primary hover:underline"
          >
            {gettext("Clear all")}
          </.link>
        </div>

        <.empty_state :if={@events == []} title={gettext("No events match")}>
          <span id="no_events">{gettext("Try a different filter, or clear them.")}</span>
        </.empty_state>

        <.table
          :if={@events != []}
          id="audit_events"
          rows={@events}
          row_id={&"event_#{&1.id}"}
          sort={@params["sort"]}
          sort_path={
            &audit_path(@current_scope, @params |> Map.delete("page") |> Map.put("sort", &1))
          }
        >
          <:col :let={event} label={gettext("Time")} sort="inserted_at">
            <span class="whitespace-nowrap">
              <.local_time
                id={"event_time_#{event.id}"}
                at={event.inserted_at}
                zone={Dwarpal.TimeZones.for_scope(@current_scope)}
                locale={@current_scope.user.locale}
                precision={:second}
              />
            </span>
          </:col>
          <:col :let={event} label={gettext("Action")} sort="action">
            <span class="font-mono text-sm">{event.action}</span>
          </:col>
          <:col :let={event} label={gettext("Actor")}>{actor_email(event)}</:col>
          <:col :let={event} label={gettext("Details")}>
            <span class="text-xs text-ink-muted">{details(event)}</span>
          </:col>
        </.table>

        <.list_footer info={@info} path={&audit_path(@current_scope, Map.put(@params, "page", &1))} />
      </div>

      <.drawer id="audit_filters_drawer">
        <:title>{gettext("Filters")}</:title>
        <form id="audit_filter_form" phx-submit="apply_filters" class="space-y-5">
          <div>
            <label for="audit_action" class={label_class()}>{gettext("Action")}</label>
            <input
              id="audit_action"
              type="text"
              name="action"
              value={@params["action"]}
              placeholder="member.removed"
              class={control_class()}
            />
          </div>
          <.combobox
            id="audit_actor"
            name="actor"
            label={gettext("Actor")}
            placeholder={gettext("Any actor")}
            options={@actors}
            selected={@params["actor"]}
          />
          <div class="grid grid-cols-2 gap-3">
            <div>
              <label for="audit_since" class={label_class()}>{gettext("From")}</label>
              <input
                id="audit_since"
                type="date"
                name="since"
                value={@params["since"]}
                class={control_class()}
              />
            </div>
            <div>
              <label for="audit_until" class={label_class()}>{gettext("To")}</label>
              <input
                id="audit_until"
                type="date"
                name="until"
                value={@params["until"]}
                class={control_class()}
              />
            </div>
          </div>
          <div class="flex items-center justify-between border-t border-line pt-4">
            <.link
              patch={audit_path(@current_scope, %{})}
              phx-click={hide_drawer("audit_filters_drawer")}
              class="text-sm font-semibold text-primary hover:underline"
            >
              {gettext("Reset all")}
            </.link>
            <.button variant="primary" phx-click={hide_drawer("audit_filters_drawer")}>
              {gettext("Apply filters")}
            </.button>
          </div>
        </form>
      </.drawer>
    </Layouts.app>
    """
  end

  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "audit:read"}})

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    members = Members.list(scope)

    {:ok,
     socket
     |> assign(actors: Enum.map(members, &{Dwarpal.Accounts.User.label(&1.user), &1.user_id}))
     |> assign(emails: Map.new(members, &{&1.user_id, Dwarpal.Accounts.User.label(&1.user)}))}
  end

  # The filters and the page are in the address.
  def handle_params(params, _uri, socket) do
    scope = socket.assigns.current_scope

    params =
      params |> Map.take(@keys ++ ["page", "sort"]) |> Map.reject(fn {_k, v} -> v == "" end)

    filters = filters(params, Dwarpal.TimeZones.for_scope(socket.assigns.current_scope))
    info = ListParams.window(Audit.count(scope, filters), ListParams.page(params), @per_page)
    order = [sort: params["sort"], limit: @per_page, offset: info.offset]
    events = Audit.list(scope, order ++ filters)
    info = Map.put(info, :rows, events)

    {:noreply,
     socket
     |> assign(params: params, events: info.rows, info: info)
     |> assign(applied: applied(params, socket.assigns.emails))
     |> assign(export_url: export_url(scope, params))}
  end

  def handle_event("apply_filters", params, socket) do
    params = Map.merge(Map.take(socket.assigns.params, ["sort"]), params)
    {:noreply, push_patch(socket, to: audit_path(socket.assigns.current_scope, params))}
  end

  def handle_event(event, %{"field" => field}, socket)
      when event in ["remove_filter", "clear_filter"] and field in @keys do
    params = Map.delete(socket.assigns.params, field) |> Map.delete("page")
    {:noreply, push_patch(socket, to: audit_path(socket.assigns.current_scope, params))}
  end

  defp applied(params, emails) do
    for {key, label} <- [
          {"action", gettext("Action")},
          {"actor", gettext("Actor")},
          {"since", gettext("From")},
          {"until", gettext("To")}
        ],
        value = params[key],
        value not in [nil, ""] do
      {key, label, if(key == "actor", do: Map.get(emails, value, value), else: value)}
    end
  end

  defp audit_path(scope, params) do
    ListParams.path(
      Workspaces.path(scope.workspace, "/audit"),
      Map.take(params, @keys ++ ["page", "sort"])
    )
  end

  @doc """
  Turns the filter query params (`"action"`, `"actor"`, `"since"`, `"until"`)
  into options for `Dwarpal.Audit.list/2` and `export_csv/2`. Shared by the
  viewer and the CSV download controller so both read the log the same way.
  The dates are days in the viewer's time zone.
  """
  def filters(params, zone) do
    [
      action: blank_to_nil(params["action"]),
      actor: blank_to_nil(params["actor"]),
      since: date_bound(params["since"], ~T[00:00:00], zone),
      until: date_bound(params["until"], ~T[23:59:59.999999], zone)
    ]
  end

  defp export_url(scope, params) do
    query =
      params
      |> Map.take(@keys)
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

  defp date_bound(value, _time, _zone) when value in [nil, ""], do: nil

  defp date_bound(value, time, zone) do
    case Date.from_iso8601(value) do
      {:ok, date} -> Dwarpal.TimeZones.to_utc(date, time, zone)
      _ -> nil
    end
  end
end
