defmodule @@WEB_MODULE@@.WorkspaceLive.Roles do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Permissions, Roles, Workspaces}
  alias @@WEB_MODULE@@.ListParams

  @per_page 10

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Roles")}
          <:subtitle>
            {gettext("What each role can do in %{workspace}.",
              workspace: @current_scope.workspace.name
            )}
          </:subtitle>
          <:actions>
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/members")}
              class={button_class(nil)}
              id="roles_members_link"
            >
              {gettext("Members")}
            </.link>
            <@@WEB_MODULE@@.DataTools.export_menu
              scope={@current_scope}
              list="roles"
              path={Workspaces.path(@current_scope.workspace, "/export/roles")}
              query={ListParams.query(@state)}
            />
            <.live_component
              module={@@WEB_MODULE@@.ImportDrawer}
              id="import_roles"
              list="roles"
              scope={@current_scope}
              path={Workspaces.path(@current_scope.workspace, "/export/roles")}
            />
            <.link
              :if={@can_manage}
              navigate={Workspaces.path(@current_scope.workspace, "/roles/new")}
              class={button_class("primary")}
              id="new_role_link"
            >
              {gettext("New role")}
            </.link>
          </:actions>
        </.header>

        <.list_toolbar
          id="role_search"
          q={@state.q}
          label={gettext("Search roles")}
          placeholder={gettext("Search by name")}
          drawer="role_filters_drawer"
          count={ListParams.count(@state)}
        >
          {ngettext("%{count} role", "%{count} roles", @info.total)}
        </.list_toolbar>

        <.applied_filters
          state={@state}
          clear_path={roles_path(@current_scope, %{})}
          chips={[
            {gettext("Search"), "q", if(@state.q == "", do: [], else: [@state.q])},
            {gettext("Type"), "type", Enum.map(@state.filters["type"], &type_label/1)},
            {gettext("Permission"), "permission", @state.filters["permission"]}
          ]}
        />

        <.empty_state :if={@info.rows == []} title={gettext("No roles match")}>
          {gettext("Try a different search, or clear the filters.")}
        </.empty_state>

        <.table :if={@info.rows != []} id="roles"
          sort={@state.sort}
          sort_path={&roles_path(@current_scope, ListParams.query(%{@state | sort: &1}))} rows={@info.rows} row_id={&row_id/1}>
          <:col :let={role} label={gettext("Role")} sort="name">
            <span class="font-semibold">{role.name}</span>
            <.badge :if={role.name in @mine} variant="primary" class="ml-1">{gettext("You")}</.badge>
            <%!-- The Type column is hidden on a phone, so the type sits under the name there. --%>
            <p class="mt-1 sm:hidden">
              <.badge variant={if role.custom, do: "info", else: "neutral"}>
                {if role.custom, do: gettext("Custom"), else: gettext("Built-in")}
              </.badge>
            </p>
          </:col>
          <:col :let={role} label={gettext("Type")} sort="type" class="max-sm:hidden">
            <.badge variant={if role.custom, do: "info", else: "neutral"}>
              {if role.custom, do: gettext("Custom"), else: gettext("Built-in")}
            </.badge>
          </:col>
          <:col :let={role} label={gettext("Permissions")}>
            <p :if={role.permissions == :all} class="text-ink-muted">
              {gettext("Everything, including permissions added later.")}
            </p>
            <p :if={role.permissions == []} class="text-ink-muted">
              {gettext("No special permissions.")}
            </p>
            <ul
              :if={is_list(role.permissions) and role.permissions != []}
              class="flex flex-wrap gap-1"
            >
              <li :for={permission <- Enum.take(role.permissions, 4)}>
                <.badge>{permission}</.badge>
              </li>
              <li :if={length(role.permissions) > 4}>
                <.badge>
                  {gettext("+%{count} more", count: length(role.permissions) - 4)}
                </.badge>
              </li>
            </ul>
          </:col>
          <:action :let={role}>
            <.row_actions
              :if={role.custom and @can_manage}
              id={"role_actions_#{role.id}"}
              label={gettext("Actions for %{name}", name: role.name)}
            >
              <:action navigate={Workspaces.path(@current_scope.workspace, "/roles/#{role.id}/edit")}>
                {gettext("Edit")}
              </:action>
              <:action
                phx-click="delete_role"
                phx-value-id={role.id}
                danger
                data-confirm={
                  gettext("Delete the %{name} role? Members keep their other roles.", name: role.name)
                }
              >
                {gettext("Delete")}
              </:action>
            </.row_actions>
          </:action>
        </.table>

        <.list_footer
          info={@info}
          path={&roles_path(@current_scope, ListParams.query(@state, &1))}
        />
      </div>

      <.drawer id="role_filters_drawer">
        <:title>{gettext("Filters")}</:title>
        <form id="role_filters" phx-submit="apply_filters">
          <.choice_group
            :if={@show_custom}
            name="type[]"
            label={gettext("Type")}
            multiple
            hint={gettext("Select one or more")}
            options={[{gettext("Built-in"), "built-in"}, {gettext("Custom"), "custom"}]}
            selected={@state.filters["type"]}
          />
          <.choice_group
            name="permission[]"
            label={gettext("Permission")}
            multiple
            hint={gettext("Roles that grant any of these")}
            options={@catalog}
            selected={@state.filters["permission"]}
          />
          <.filter_actions drawer="role_filters_drawer" reset_path={roles_path(@current_scope, %{})} />
        </form>
      </.drawer>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    show_custom = Roles.allow_custom?()

    {:ok,
     assign(socket,
       show_custom: show_custom,
       can_manage: show_custom and Dwarpal.can?(scope, "roles:manage"),
       mine: scope.membership.roles,
       catalog: Permissions.catalog()
     )}
  end

  # The search, filters and page live in the address.
  def handle_params(params, _uri, socket) do
    defs = %{"type" => ~w(built-in custom), "permission" => socket.assigns.catalog}
    {:noreply, socket |> assign(state: ListParams.parse(params, defs)) |> load()}
  end

  def handle_event("search", params, socket), do: {:noreply, move(socket, :search, params)}
  def handle_event("apply_filters", params, socket), do: {:noreply, move(socket, :apply, params)}
  def handle_event("remove_filter", params, socket), do: {:noreply, move(socket, :remove, params)}
  def handle_event("clear_filter", params, socket), do: {:noreply, move(socket, :clear, params)}

  def handle_event("delete_role", %{"id" => id}, socket) do
    case Roles.delete(socket.assigns.current_scope, id) do
      {:ok, _role} ->
        {:noreply, socket |> put_flash(:info, gettext("Role deleted.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  defp move(socket, kind, params) do
    push_patch(socket,
      to:
        roles_path(
          socket.assigns.current_scope,
          ListParams.next_query(socket.assigns.state, kind, params)
        )
    )
  end

  def handle_info({:data_imported, _list}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp sort_keys do
    %{
      "name" => & &1.name,
      "type" => & &1.custom
    }
  end

  defp load(socket) do
    %{state: state, current_scope: scope, show_custom: show_custom} = socket.assigns

    assign(socket,
      info: ListParams.paginate(matching(scope, show_custom, state), state.page, @per_page)
    )
  end

  @doc false
  # The roles that match the search and filters, in order. The export uses it too.
  def matching(scope, show_custom, state) do
    custom =
      if show_custom,
        do:
          for(
            role <- Roles.list(scope),
            do: %{id: role.id, name: role.name, permissions: role.permissions, custom: true}
          ),
        else: []

    (Enum.map(Permissions.describe(), &Map.put(&1, :id, nil)) ++ custom)
    |> Enum.filter(&matches?(&1, state))
    |> ListParams.sort_rows(state.sort, sort_keys())
  end

  defp matches?(role, %{q: q, filters: filters}) do
    (q == "" or String.contains?(String.downcase(role.name), String.downcase(q))) and
      type_matches?(role, filters["type"]) and permission_matches?(role, filters["permission"])
  end

  defp type_matches?(_role, []), do: true

  defp type_matches?(role, types),
    do: if(role.custom, do: "custom" in types, else: "built-in" in types)

  defp permission_matches?(_role, []), do: true
  defp permission_matches?(%{permissions: :all}, _wanted), do: true
  defp permission_matches?(role, wanted), do: Enum.any?(wanted, &(&1 in role.permissions))

  defp row_id(%{custom: true, id: id}), do: "custom_role_#{id}"
  defp row_id(%{name: name}), do: "role_#{name}"

  defp type_label("custom"), do: gettext("Custom")
  defp type_label("built-in"), do: gettext("Built-in")

  defp roles_path(scope, query),
    do: ListParams.path(Workspaces.path(scope.workspace, "/roles"), query)

  defp message(:forbidden), do: gettext("You cannot manage roles.")
  defp message(:disabled), do: gettext("Custom roles are turned off.")
  defp message(:not_found), do: gettext("That role no longer exists.")
  defp message(_other), do: gettext("Something went wrong.")
end
