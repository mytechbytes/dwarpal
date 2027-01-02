defmodule @@WEB_MODULE@@.AdminLive.Audit do
  @moduledoc "The events of the whole platform, newest first. Needs `platform_audit:read`."
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Admin, Audit}
  alias @@WEB_MODULE@@.{AppShell, ListParams}

  @per_page 30

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_audit:read"}})

  @impl true
  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Audit log")}
        <:subtitle>{gettext("Everything recorded across the platform.")}</:subtitle>
        <:actions>
          <@@WEB_MODULE@@.DataTools.export_menu
            scope={@current_scope}
            list="platform_audit"
            path={Dwarpal.Admin.path("/export/audit")}
            query={%{sort: @sort}}
          />
        </:actions>
      </.header>

      <.empty_state :if={@info.rows == []} title={gettext("No events")}>
        {gettext("Nothing has been recorded yet.")}
      </.empty_state>

      <.table
        :if={@info.rows != []}
        id="audit_events"
        rows={@info.rows}
        row_id={&"event_#{&1.id}"}
        sort={@sort}
        sort_path={&audit_path(1, &1)}
      >
        <:col :let={event} label={gettext("When")} sort="inserted_at">
          <.local_time
            id={"event_time_#{event.id}"}
            at={event.inserted_at}
            zone={@zone}
            locale={@current_scope.user.locale}
          />
        </:col>
        <:col :let={event} label={gettext("Event")} sort="action">
          <span class="font-mono text-xs">{event.action}</span>
        </:col>
        <:col :let={event} label={gettext("Who")}>{@actors[event.actor_id] || "–"}</:col>
        <:col :let={event} label={gettext("IP address")}>{event.ip || "–"}</:col>
      </.table>

      <.list_footer info={@info} path={&audit_path(&1, @sort)} />
    </AppShell.admin>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    zone = Dwarpal.TimeZones.for_scope(socket.assigns.current_scope)

    {:ok, assign(socket, page_title: gettext("Audit log"), zone: zone)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    scope = socket.assigns.current_scope
    %{page: page, sort: sort} = ListParams.parse(params, %{})
    info = ListParams.window(Audit.count_platform(scope), page, @per_page)
    events = Audit.list_platform(scope, sort: sort, limit: @per_page, offset: info.offset)

    {:noreply,
     assign(socket,
       sort: sort,
       info: Map.put(info, :rows, events),
       actors: actors(scope, events)
     )}
  end

  # Who did it, for those who may look people up.
  defp actors(scope, events) do
    ids = events |> Enum.map(& &1.actor_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    if Dwarpal.platform_can?(scope, "platform_users:read") do
      Map.new(ids, fn id ->
        user = Admin.get_user(scope, id)
        {id, user && user.email}
      end)
    else
      %{}
    end
  end

  defp audit_path(page, sort),
    do: ListParams.path(Admin.path("/audit"), %{"page" => page, "sort" => sort})
end
