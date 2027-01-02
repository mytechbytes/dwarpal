defmodule @@WEB_MODULE@@.AdminLive.Workspaces do
  use @@WEB_MODULE@@, :live_view

  alias @@WEB_MODULE@@.AppShell

  alias Dwarpal.{Admin, Workspaces}
  alias Dwarpal.Workspaces.Workspace
  alias @@WEB_MODULE@@.ListParams

  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Workspaces")}
          <:subtitle>{gettext("Search workspaces across the platform.")}</:subtitle>
          <:actions>
            <@@WEB_MODULE@@.DataTools.export_menu
              scope={@current_scope}
              list="platform_workspaces"
              path={Dwarpal.Admin.path("/export/workspaces")}
              query={%{q: @q, status: @statuses, sort: @sort}}
            />
            <.link
              :if={@can_create}
              navigate={Dwarpal.Admin.path("/workspaces/new")}
              id="new_workspace"
              class={button_class("primary")}
            >
              {gettext("New workspace")}
            </.link>
          </:actions>
        </.header>

        <div class="flex flex-wrap items-center gap-3">
          <.form
            for={@form}
            id="workspace_search_form"
            phx-change="search"
            phx-submit="search"
            class="w-full sm:w-80"
          >
            <div class="relative">
              <.icon
                name="hero-magnifying-glass"
                class="pointer-events-none absolute left-3 top-3 size-4 text-ink-faint"
              />
              <input
                type="search"
                name="q"
                value={@form[:q].value}
                placeholder={gettext("Search by name or slug")}
                aria-label={gettext("Search workspaces")}
                phx-debounce="300"
                class={[control_class(), "pl-9"]}
              />
            </div>
          </.form>
          <.filter_button drawer="workspace_filters_drawer" count={length(@statuses)} />
          <span class="flex-1"></span>
          <span class="text-sm text-ink-muted">
            {ngettext("%{count} workspace", "%{count} workspaces", @info.total)}
          </span>
        </div>

        <div :if={@statuses != []} id="applied_filters" class="flex flex-wrap items-center gap-1.5">
          <.filter_chip label={gettext("Status")} field="status" values={@statuses} />
          <.link
            patch={workspaces_path(%{"q" => @q})}
            class="ml-1 text-xs font-semibold text-primary hover:underline"
          >
            {gettext("Clear all")}
          </.link>
        </div>

        <div :if={@workspaces == []} class="text-sm text-ink-faint" id="no_workspaces">
          {gettext("No workspaces match.")}
        </div>

        <.table
          :if={@workspaces != []}
          id="workspace_list"
          rows={@workspaces}
          row_id={&"workspace_#{&1.id}"}
          sort={@sort}
          sort_path={&workspaces_path(%{"q" => @q, "status" => @statuses, "sort" => &1})}
        >
          <:col :let={workspace} label={gettext("Name")} sort="name">
            <.link
              navigate={Dwarpal.Admin.path("/workspaces/#{workspace.id}")}
              id={"show_#{workspace.id}"}
              class="font-medium hover:underline"
            >
              {workspace.name}
            </.link>
          </:col>
          <:col :let={workspace} label={gettext("Address")} sort="slug" class="max-sm:hidden">
            /{workspace.slug}
          </:col>
          <:col :let={workspace} label={gettext("Created")} sort="inserted_at" class="max-sm:hidden">
            {Calendar.strftime(workspace.inserted_at, "%d %b %Y")}
          </:col>
          <:col :let={workspace} label={gettext("Status")} sort="status">
              <div class="flex gap-1">
                <.badge
                  :if={workspace.status == "suspended"}
                  variant="error"
                  id={"ws_suspended_#{workspace.id}"}
                >
                  {gettext("Suspended")}
                </.badge>
                <.badge :if={workspace.deleted_at} variant="warning">
                  {gettext("Deleted")}
                </.badge>
                <.badge
                  :if={@plans[workspace.id].status != :active}
                  variant={if @plans[workspace.id].status == :trial, do: "info", else: "warning"}
                  id={"plan_#{workspace.id}"}
                >
                  {plan_label(@plans[workspace.id])}
                </.badge>
              </div>
          </:col>
          <:col :let={workspace} label={gettext("Actions")}>

            <div
              :if={@can_manage_plans and is_nil(workspace.deleted_at)}
              class="flex flex-wrap items-center gap-2"
            >
              <.button
                phx-click="plan"
                phx-value-id={workspace.id}
                phx-value-change="extend"
                size="sm"
                id={"extend_#{workspace.id}"}
              >
                {gettext("Add 14 trial days")}
              </.button>
              <.button
                phx-click="plan"
                phx-value-id={workspace.id}
                phx-value-change="activate"
                size="sm"
                id={"activate_#{workspace.id}"}
              >
                {gettext("Activate plan")}
              </.button>
              <.button
                :if={@plans[workspace.id].status != :expired}
                phx-click="plan"
                phx-value-id={workspace.id}
                phx-value-change="expire"
                variant="danger-soft"
                size="sm"
                id={"expire_#{workspace.id}"}
                data-confirm={gettext("End this workspace's plan now?")}
              >
                {gettext("End plan")}
              </.button>
            </div>

            <div :if={@can_suspend and is_nil(workspace.deleted_at)} class="flex flex-wrap gap-2">
              <.button
                :if={workspace.status != "suspended"}
                phx-click="suspend"
                phx-value-id={workspace.id}
                variant="danger-soft"
                size="sm"
                id={"suspend_ws_#{workspace.id}"}
                data-confirm={
                  gettext("Suspend this workspace? Members will lose access until it is lifted.")
                }
              >
                {gettext("Suspend")}
              </.button>
              <.button
                :if={workspace.status == "suspended"}
                phx-click="unsuspend"
                phx-value-id={workspace.id}
                size="sm"
                id={"unsuspend_ws_#{workspace.id}"}
              >
                {gettext("Lift suspension")}
              </.button>
            </div>
          </:col>
        </.table>

        <.list_footer
          info={@info}
          path={&workspaces_path(%{"q" => @q, "status" => @statuses, "page" => &1})}
        />
      </div>

      <.drawer id="workspace_filters_drawer">
        <:title>{gettext("Filters")}</:title>
        <form id="workspace_filters" phx-submit="apply_filters">
          <.choice_group
            name="status[]"
            label={gettext("Status")}
            multiple
            hint={gettext("Select one or more")}
            options={@status_options}
            selected={@statuses}
          />
          <div class="flex items-center justify-between border-t border-line pt-4">
            <.link
              patch={workspaces_path(%{"q" => @q})}
              phx-click={hide_drawer("workspace_filters_drawer")}
              class="text-sm font-semibold text-primary hover:underline"
            >
              {gettext("Reset all")}
            </.link>
            <.button variant="primary" phx-click={hide_drawer("workspace_filters_drawer")}>
              {gettext("Apply filters")}
            </.button>
          </div>
        </form>
      </.drawer>
    </AppShell.admin>
    """
  end

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_workspaces:read"}})

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(
       status_options: [{gettext("Suspended"), "suspended"}, {gettext("Deleted"), "deleted"}],
       can_suspend: Dwarpal.platform_can?(scope, "platform_workspaces:suspend"),
       can_create: Dwarpal.platform_can?(scope, "platform_workspaces:manage"),
       can_manage_plans:
         Dwarpal.Plans.enabled?() and
           Dwarpal.platform_can?(scope, "platform_workspaces:manage_plans")
     )}
  end

  @per_page 20
  @status_values ~w(suspended deleted)

  # The search, the status filter and the page are in the address.
  def handle_params(params, _uri, socket) do
    q = String.trim(params["q"] || "")
    statuses = params["status"] |> ListParams.list() |> Enum.filter(&(&1 in @status_values))

    {:noreply,
     socket
     |> assign(
       q: q,
       statuses: statuses,
       sort: ListParams.sort(params),
       form: to_form(%{"q" => q}),
       page: ListParams.page(params)
     )
     |> load()}
  end

  def handle_event("search", %{"q" => q}, socket),
    do:
      {:noreply,
       push_patch(socket,
         to:
           workspaces_path(%{
             "q" => q,
             "status" => socket.assigns.statuses,
             "sort" => socket.assigns.sort
           })
       )}

  def handle_event("apply_filters", params, socket),
    do:
      {:noreply,
       push_patch(socket,
         to:
           workspaces_path(%{
             "q" => socket.assigns.q,
             "status" => params["status"],
             "sort" => socket.assigns.sort
           })
       )}

  def handle_event(event, %{"field" => "status"} = params, socket)
      when event in ["remove_filter", "clear_filter"] do
    statuses =
      case params do
        %{"value" => value} when event == "remove_filter" ->
          List.delete(socket.assigns.statuses, value)

        _ ->
          []
      end

    {:noreply,
     push_patch(socket,
       to:
         workspaces_path(%{
           "q" => socket.assigns.q,
           "status" => statuses,
           "sort" => socket.assigns.sort
         })
     )}
  end

  def handle_event("suspend", %{"id" => id}, socket),
    do: {:noreply, act(socket, :suspend_workspace, id)}

  def handle_event("unsuspend", %{"id" => id}, socket),
    do: {:noreply, act(socket, :unsuspend_workspace, id)}

  def handle_event("plan", %{"id" => id, "change" => change}, socket) do
    change =
      case change do
        "extend" -> {:extend_trial, 14}
        "activate" -> :activate
        "expire" -> :expire
      end

    case Admin.change_plan(socket.assigns.current_scope, id, change) do
      :ok ->
        {:noreply, socket |> put_flash(:info, gettext("Done.")) |> load()}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, gettext("You are not allowed to do that."))}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, gettext("That workspace could not be found."))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, gettext("The plan could not be changed."))}
    end
  end

  defp act(socket, fun, id) do
    case apply(Workspaces, fun, [socket.assigns.current_scope, id]) do
      {:ok, %Workspace{}} ->
        socket |> put_flash(:info, gettext("Done.")) |> load()

      {:error, :forbidden} ->
        put_flash(socket, :error, gettext("You are not allowed to do that."))

      {:error, _} ->
        put_flash(socket, :error, gettext("That workspace could not be found."))
    end
  end

  defp load(socket) do
    %{q: q, statuses: statuses, page: page, sort: sort, current_scope: scope} =
      socket.assigns

    total = Admin.count_workspaces(scope, q, status: statuses)
    info = ListParams.window(total, page, @per_page)

    workspaces =
      Admin.search_workspaces(scope, q,
        status: statuses,
        sort: sort,
        limit: @per_page,
        offset: info.offset
      )

    assign(socket,
      workspaces: workspaces,
      plans: Map.new(workspaces, &{&1.id, Dwarpal.Plans.status(&1)}),
      info: Map.put(info, :rows, workspaces)
    )
  end

  defp plan_label(%{status: :expired}), do: gettext("Plan ended")

  defp plan_label(%{status: :trial, days_left: days}),
    do: ngettext("Trial, %{count} day left", "Trial, %{count} days left", days)

  defp workspaces_path(query),
    do: ListParams.path(Dwarpal.Admin.path("/workspaces"), query)
end
