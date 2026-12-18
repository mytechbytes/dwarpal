defmodule @@WEB_MODULE@@.AdminLive.Workspaces do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Admin, Workspaces}
  alias Dwarpal.Workspaces.Workspace
  alias @@WEB_MODULE@@.ListParams

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Workspaces")}
          <:subtitle>{gettext("Search workspaces across the platform.")}</:subtitle>
          <:actions>
            <.link navigate={~p"/admin/users"} class={button_class(nil)} id="admin_users_link">
              {gettext("Users")}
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

        <ul
          :if={@workspaces != []}
          class="divide-y divide-line rounded-card border border-line bg-surface px-4 shadow-card"
          id="workspace_list"
        >
          <li :for={workspace <- @workspaces} id={"workspace_#{workspace.id}"} class="py-3 space-y-2">
            <div class="flex items-center justify-between gap-2">
              <div>
                <p class="font-medium">{workspace.name}</p>
                <p class="text-xs text-ink-faint">/{workspace.slug}</p>
              </div>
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
              </div>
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
          </li>
        </ul>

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
    </Layouts.app>
    """
  end

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_workspaces:read"}})

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(
       status_options: [{gettext("Suspended"), "suspended"}, {gettext("Deleted"), "deleted"}],
       can_suspend: Dwarpal.platform_can?(scope, "platform_workspaces:suspend")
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
       form: to_form(%{"q" => q}),
       page: ListParams.page(params)
     )
     |> load()}
  end

  def handle_event("search", %{"q" => q}, socket),
    do:
      {:noreply,
       push_patch(socket, to: workspaces_path(%{"q" => q, "status" => socket.assigns.statuses}))}

  def handle_event("apply_filters", params, socket),
    do:
      {:noreply,
       push_patch(socket,
         to: workspaces_path(%{"q" => socket.assigns.q, "status" => params["status"]})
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
     push_patch(socket, to: workspaces_path(%{"q" => socket.assigns.q, "status" => statuses}))}
  end

  def handle_event("suspend", %{"id" => id}, socket),
    do: {:noreply, act(socket, :suspend_workspace, id)}

  def handle_event("unsuspend", %{"id" => id}, socket),
    do: {:noreply, act(socket, :unsuspend_workspace, id)}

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
    %{q: q, statuses: statuses, page: page} = socket.assigns

    workspaces =
      socket.assigns.current_scope
      |> Admin.search_workspaces(q, limit: 500)
      |> Enum.filter(fn workspace ->
        statuses == [] or
          ("suspended" in statuses and workspace.status == "suspended") or
          ("deleted" in statuses and not is_nil(workspace.deleted_at))
      end)

    info = ListParams.paginate(workspaces, page, @per_page)
    assign(socket, workspaces: info.rows, info: info)
  end

  defp workspaces_path(query), do: ListParams.path(~p"/admin/workspaces", query)
end
