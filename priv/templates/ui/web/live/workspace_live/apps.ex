defmodule @@WEB_MODULE@@.WorkspaceLive.Apps do
  use @@WEB_MODULE@@, :live_view

  # Needs apps:manage; a user demoted while the page is open is sent away.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "apps:manage"}})

  alias Dwarpal.{Apps, Workspaces}
  alias @@WEB_MODULE@@.ListParams

  @per_page 10

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.settings_shell scope={@current_scope} active={:apps}>
        <div class="space-y-5">
          <.header>
            {gettext("Apps")}
            <:subtitle>
              {gettext("Switch apps on or off for %{workspace}. Switching one off keeps its data.",
                workspace: @current_scope.workspace.name
              )}
            </:subtitle>
            <:actions>
              <@@WEB_MODULE@@.DataTools.export_menu
                scope={@current_scope}
                list="apps"
                path={Workspaces.path(@current_scope.workspace, "/export/apps")}
                query={ListParams.query(@state)}
              />
              <.link navigate={Workspaces.path(@current_scope.workspace)} class={button_class(nil)}>
                {gettext("Back")}
              </.link>
            </:actions>
          </.header>

          <.list_toolbar
            id="app_search"
            q={@state.q}
            label={gettext("Search apps")}
            placeholder={gettext("Search by name")}
            drawer="app_filters_drawer"
            count={ListParams.count(@state)}
          >
            {ngettext("%{count} app", "%{count} apps", @info.total)}
          </.list_toolbar>

          <.applied_filters
            state={@state}
            clear_path={apps_path(@current_scope, %{})}
            chips={[
              {gettext("Search"), "q", if(@state.q == "", do: [], else: [@state.q])},
              {gettext("Status"), "status", Enum.map(@state.filters["status"], &status_label/1)}
            ]}
          />

          <.empty_state :if={@info.rows == []} title={gettext("No apps match")}>
            {gettext("Try a different search, or clear the filters.")}
          </.empty_state>

          <.table :if={@info.rows != []} id="apps"
          sort={@state.sort}
          sort_path={&apps_path(@current_scope, ListParams.query(%{@state | sort: &1}))} rows={@info.rows} row_id={&"app_#{&1.id}"}>
            <:col :let={app} label={gettext("App")} sort="name">
              <span class="font-semibold">{app.name}</span>
            </:col>
            <:col :let={app} label={gettext("Status")} sort="status">
              <.badge variant={if app.enabled?, do: "success", else: "neutral"}>
                {if app.enabled?, do: gettext("On"), else: gettext("Off")}
              </.badge>
            </:col>
            <:action :let={app}>
              <div class="flex justify-end">
                <.button
                  phx-click="toggle"
                  phx-value-id={app.id}
                  phx-value-to={to_string(not app.enabled?)}
                  variant={if app.enabled?, do: "danger-soft", else: "primary"}
                  size="sm"
                >
                  {if app.enabled?, do: gettext("Switch off"), else: gettext("Switch on")}
                </.button>
              </div>
            </:action>
          </.table>

          <.list_footer
            info={@info}
            path={&apps_path(@current_scope, ListParams.query(@state, &1))}
          />
        </div>

        <.drawer id="app_filters_drawer">
          <:title>{gettext("Filters")}</:title>
          <form id="app_filters" phx-submit="apply_filters">
            <.choice_group
              name="status[]"
              label={gettext("Status")}
              multiple
              hint={gettext("Select one or more")}
              options={[{gettext("On"), "on"}, {gettext("Off"), "off"}]}
              selected={@state.filters["status"]}
            />
            <.filter_actions drawer="app_filters_drawer" reset_path={apps_path(@current_scope, %{})} />
          </form>
        </.drawer>
      </.settings_shell>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket), do: {:ok, socket}

  # The search, filters and page live in the address.
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket |> assign(state: ListParams.parse(params, %{"status" => ~w(on off)})) |> load()}
  end

  def handle_event("search", params, socket), do: {:noreply, move(socket, :search, params)}
  def handle_event("apply_filters", params, socket), do: {:noreply, move(socket, :apply, params)}
  def handle_event("remove_filter", params, socket), do: {:noreply, move(socket, :remove, params)}
  def handle_event("clear_filter", params, socket), do: {:noreply, move(socket, :clear, params)}

  def handle_event("toggle", %{"id" => id, "to" => to}, socket) do
    scope = socket.assigns.current_scope
    result = if to == "true", do: Apps.enable(scope, id), else: Apps.disable(scope, id)

    case result do
      {:ok, app} ->
        message =
          if app.enabled?,
            do: gettext("%{app} is now on.", app: app.name),
            else: gettext("%{app} is now off.", app: app.name)

        {:noreply, socket |> put_flash(:info, message) |> load()}

      {:error, :forbidden} ->
        {:noreply, socket |> put_flash(:error, gettext("You cannot change apps.")) |> load()}

      {:error, :unknown_app} ->
        {:noreply, socket |> put_flash(:error, gettext("That app does not exist.")) |> load()}

      {:error, :app_not_in_plan} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("This app is not included in the workspace's plan."))
         |> load()}
    end
  end

  defp move(socket, kind, params) do
    push_patch(socket,
      to:
        apps_path(
          socket.assigns.current_scope,
          ListParams.next_query(socket.assigns.state, kind, params)
        )
    )
  end

  defp sort_keys do
    %{
      "name" => & &1.name,
      "status" => & &1.enabled?
    }
  end

  defp load(socket) do
    %{state: state, current_scope: scope} = socket.assigns

    assign(socket,
      info: ListParams.paginate(matching(Apps.list(scope), state), state.page, @per_page)
    )
  end

  @doc false
  # The apps that match the search and filters, in order.
  def matching(apps, state) do
    apps
    |> Enum.filter(fn app ->
      (state.q == "" or String.contains?(String.downcase(app.name), String.downcase(state.q))) and
        (state.filters["status"] == [] or
           if(app.enabled?, do: "on", else: "off") in state.filters["status"])
    end)
    |> ListParams.sort_rows(state.sort, sort_keys())
  end

  defp status_label("on"), do: gettext("On")
  defp status_label("off"), do: gettext("Off")

  defp apps_path(scope, query),
    do: ListParams.path(Workspaces.path(scope.workspace, "/apps"), query)
end
