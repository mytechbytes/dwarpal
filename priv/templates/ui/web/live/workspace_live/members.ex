defmodule @@WEB_MODULE@@.WorkspaceLive.Members do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Members, Permissions, Workspaces}
  # @@IF departments@@
  alias @@APP_MODULE@@.Departments
  alias @@APP_MODULE@@.Departments.Members, as: DepartmentMembers
  alias @@APP_MODULE@@.Departments.Reporting
  # @@END departments@@
  alias @@WEB_MODULE@@.ListParams

  on_mount(
    {Dwarpal.Auth.LiveHooks, {:require_recent_auth, events: ~w(make_owner), builtin: true}}
  )

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Members")}
        <:subtitle>{@current_scope.workspace.name}</:subtitle>
        <:actions>
          <.can scope={@current_scope} permission="members:manage">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/invitations")}
              id="invitations_link"
              class={button_class("primary")}
            >
              {gettext("Invite people")}
            </.link>
          </.can>
          <.link
            navigate={Workspaces.path(@current_scope.workspace, "/roles")}
            id="roles_link"
            class={button_class(nil)}
          >
            {gettext("Roles")}
          </.link>
          <%!-- @@IF departments@@ --%>
          <.link
            navigate={Workspaces.path(@current_scope.workspace, "/departments")}
            id="departments_link"
            class={button_class(nil)}
          >
            {gettext("Departments")}
          </.link>
          <%!-- @@END departments@@ --%>
          <button
            id="leave_workspace"
            phx-click="leave"
            data-confirm={gettext("Leave this workspace?")}
            class={button_class(nil)}
          >
            {gettext("Leave workspace")}
          </button>
        </:actions>
      </.header>

      <%!-- Toolbar: search, the filters drawer, and the filters in force. --%>
      <div class="flex flex-wrap items-center gap-3">
        <.form
          for={%{}}
          id="member_search"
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
              value={@filters.q}
              placeholder={gettext("Search by name or email")}
              aria-label={gettext("Search members")}
              phx-debounce="300"
              class={[control_class(), "pl-9"]}
            />
          </div>
        </.form>
        <.filter_button drawer="member_filters_drawer" count={filter_count(@filters)} />
        <span class="flex-1"></span>
        <span class="text-sm text-ink-muted">
          {ngettext("%{count} member", "%{count} members", @total)}
        </span>
      </div>

      <div
        :if={filter_count(@filters) > 0}
        id="applied_filters"
        class="flex flex-wrap items-center gap-1.5"
      >
        <.filter_chip
          :if={@filters.q != ""}
          label={gettext("Search")}
          field="q"
          values={[@filters.q]}
        />
        <.filter_chip
          :if={@filters.roles != []}
          label={gettext("Role")}
          field="role"
          values={@filters.roles}
        />
        <%!-- @@IF departments@@ --%>
        <.filter_chip
          :if={@filters.departments != []}
          label={gettext("Department")}
          field="department"
          values={department_names(@department_options, @filters.departments)}
        />
        <%!-- @@END departments@@ --%>
        <.link
          patch={members_path(@current_scope, %{})}
          class="ml-1 text-xs font-semibold text-primary hover:underline"
        >
          {gettext("Clear all")}
        </.link>
      </div>

      <.empty_state :if={@visible == []} title={gettext("No members match")}>
        {gettext("Try a different search, or clear the filters.")}
      </.empty_state>

      <.table :if={@visible != []} id="members" rows={@visible} row_id={&"member_#{&1.user_id}"}>
        <:col :let={member} label={gettext("Member")}>
          <div class="flex items-center gap-3">
            <.avatar name={member.user.name} email={member.user.email} size="sm" />
            <div class="min-w-0">
              <p class="truncate font-semibold">{member.user.name || member.user.email}</p>
              <p class="truncate text-xs text-ink-muted">{member.user.email}</p>
              <.badge
                :if={MapSet.member?(@unenrolled, member.user_id)}
                variant="warning"
                id={"no_two_factor_#{member.user_id}"}
              >
                {gettext("No two-factor")}
              </.badge>
            </div>
          </div>
        </:col>
        <:col :let={member} label={gettext("Roles")}>
          <.badge
            :for={role <- member.roles}
            class="mr-1"
            variant={if role == "owner", do: "primary", else: "neutral"}
          >
            {role}
          </.badge>
        </:col>
        <%!-- @@IF departments@@ --%>
        <:col :let={member} label={gettext("Department")} class="max-md:hidden">
          <% primary = @primaries[member.user_id] %>
          <% others = max(length(Map.get(@department_ids, member.user_id, [])) - 1, 0) %>
          <span :if={primary} id={"member_department_#{member.user_id}"}>
            {primary.department.name}
            <span :if={others > 0} class="text-ink-muted">
              {gettext("+%{count}", count: others)}
            </span>
          </span>
          <span :if={is_nil(primary)} class="text-ink-muted">—</span>
        </:col>
        <:col :let={member} label={gettext("Manager")} class="max-md:hidden">
          <% manager = @by_id[@manager_ids[member.id]] %>
          <span :if={manager} id={"member_manager_#{member.user_id}"}>
            {manager.user.name || manager.user.email}
          </span>
          <span :if={is_nil(manager)} class="text-ink-muted">—</span>
        </:col>
        <%!-- @@END departments@@ --%>
        <:action :let={member}>
          <.can scope={@current_scope} permission="members:manage">
            <% confirm_owner =
              gettext("Make %{email} an owner and step down? You keep your other roles.",
                email: member.user.email
              ) %>
            <% confirm_remove = gettext("Remove %{email}?", email: member.user.email) %>
            <div :if={member.user_id != @current_scope.user.id}>
              <%!-- Wide screens show the actions; a phone gets one menu. --%>
              <div
                id={"member_actions_#{member.user_id}"}
                class="flex justify-end gap-2 max-sm:hidden"
              >
                <button
                  :if={@is_owner and "owner" not in member.roles}
                  phx-click="make_owner"
                  phx-value-user-id={member.user_id}
                  data-confirm={confirm_owner}
                  class={button_class("outline", "sm")}
                >
                  {gettext("Make owner")}
                </button>
                <button
                  phx-click="edit"
                  phx-value-user-id={member.user_id}
                  class={button_class("outline", "sm")}
                >
                  {gettext("Change roles")}
                </button>
                <%!-- @@IF departments@@ --%>
                <button
                  :if={@can_manage_departments}
                  phx-click="edit_manager"
                  phx-value-user-id={member.user_id}
                  id={"change_manager_#{member.user_id}"}
                  class={button_class("outline", "sm")}
                >
                  {gettext("Change manager")}
                </button>
                <%!-- @@END departments@@ --%>
                <button
                  phx-click="remove"
                  phx-value-user-id={member.user_id}
                  data-confirm={confirm_remove}
                  class={button_class("danger-soft", "sm")}
                >
                  {gettext("Remove")}
                </button>
              </div>
              <div class="flex justify-end sm:hidden">
                <.dropdown
                  id={"member_menu_#{member.user_id}"}
                  label={gettext("Actions for %{email}", email: member.user.email)}
                >
                  <:item
                    :if={@is_owner and "owner" not in member.roles}
                    phx-click="make_owner"
                    phx-value-user-id={member.user_id}
                    data-confirm={confirm_owner}
                  >
                    {gettext("Make owner")}
                  </:item>
                  <:item phx-click="edit" phx-value-user-id={member.user_id}>
                    {gettext("Change roles")}
                  </:item>
                  <%!-- @@IF departments@@ --%>
                  <:item
                    :if={@can_manage_departments}
                    phx-click="edit_manager"
                    phx-value-user-id={member.user_id}
                  >
                    {gettext("Change manager")}
                  </:item>
                  <%!-- @@END departments@@ --%>
                  <:item
                    phx-click="remove"
                    phx-value-user-id={member.user_id}
                    data-confirm={confirm_remove}
                    danger
                  >
                    {gettext("Remove")}
                  </:item>
                </.dropdown>
              </div>
            </div>
          </.can>
        </:action>
      </.table>

      <.list_footer
        info={@info}
        path={&members_path(@current_scope, %{@filters | page: &1})}
      />

      <%!-- Edit roles: a short form, so it opens in a drawer over the list. --%>
      <.drawer
        :if={@editing_member}
        id="edit_roles_drawer"
        show
        on_cancel={JS.push("cancel")}
      >
        <:title>{gettext("Change roles")}</:title>
        <p class="mb-4 text-sm text-ink-muted">{@editing_member.user.email}</p>
        <form id="roles_form" phx-submit="save_roles" class="space-y-3">
          <input type="hidden" name="user_id" value={@editing_member.user_id} />
          <label :for={role <- @roles} class="flex cursor-pointer items-center gap-2.5 text-sm">
            <input
              type="checkbox"
              name="roles[]"
              value={role.name}
              checked={role.name in @editing_member.roles}
              disabled={not role.grantable?}
              class="size-[18px] rounded-[4px] accent-primary"
            />
            {role.name}
          </label>
          <div class="flex gap-2 pt-2">
            <.button variant="primary">{gettext("Save roles")}</.button>
            <button type="button" phx-click="cancel" class={button_class("outline")}>
              {gettext("Cancel")}
            </button>
          </div>
        </form>
      </.drawer>

      <%!-- @@IF departments@@ --%>
      <%!-- Change manager: one choice, so it opens in a drawer too. --%>
      <.drawer
        :if={@managing_member}
        id="edit_manager_drawer"
        show
        on_cancel={JS.push("cancel_manager")}
      >
        <:title>{gettext("Change manager")}</:title>
        <p class="mb-4 text-sm text-ink-muted">{@managing_member.user.email}</p>
        <form id="manager_form" phx-submit="save_manager" class="space-y-4">
          <input type="hidden" name="user_id" value={@managing_member.user_id} />
          <div>
            <label for="manager_id" class={label_class()}>{gettext("Reports to")}</label>
            <select id="manager_id" name="manager_id" class={control_class()}>
              <option value="">{gettext("No manager")}</option>
              <option
                :for={m <- @manager_choices}
                value={m.user_id}
                selected={m.id == @manager_ids[@managing_member.id]}
              >
                {m.user.name || m.user.email}
              </option>
            </select>
          </div>
          <div class="flex gap-2 pt-2">
            <.button variant="primary">{gettext("Save manager")}</.button>
            <button type="button" phx-click="cancel_manager" class={button_class("outline")}>
              {gettext("Cancel")}
            </button>
          </div>
        </form>
      </.drawer>
      <%!-- @@END departments@@ --%>

      <.drawer id="member_filters_drawer">
        <:title>{gettext("Filters")}</:title>
        <form id="member_filters" phx-submit="apply_filters">
          <.choice_group
            name="role[]"
            label={gettext("Role")}
            multiple
            hint={gettext("Select one or more")}
            options={Enum.map(@roles, & &1.name)}
            selected={@filters.roles}
          />
          <%!-- @@IF departments@@ --%>
          <.choice_group
            :if={@department_options != []}
            name="department[]"
            label={gettext("Department")}
            multiple
            hint={gettext("People in any of these")}
            options={@department_options}
            selected={@filters.departments}
          />
          <%!-- @@END departments@@ --%>
          <div class="flex items-center justify-between border-t border-line pt-4">
            <.link
              patch={members_path(@current_scope, %{})}
              phx-click={hide_drawer("member_filters_drawer")}
              class="text-sm font-semibold text-primary hover:underline"
            >
              {gettext("Reset all")}
            </.link>
            <div class="flex gap-2">
              <button
                type="button"
                phx-click={hide_drawer("member_filters_drawer")}
                class={button_class("outline")}
              >
                {gettext("Cancel")}
              </button>
              <.button variant="primary" phx-click={hide_drawer("member_filters_drawer")}>
                {gettext("Apply filters")}
              </.button>
            </div>
          </div>
        </form>
      </.drawer>
    </Layouts.app>
    """
  end

  @per_page 10

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       editing: nil,
       # @@IF departments@@
       managing: nil,
       filters: %{q: "", roles: [], departments: [], page: 1}
       # @@ELSE departments@@
       # ~ filters: %{q: "", roles: [], page: 1}
       # @@END departments@@
     )
     |> load()}
  end

  # Filters and the page live in the address, so a filtered list can be shared
  # and the back button works. They are read here, not on the server's state.
  def handle_params(params, _uri, socket) do
    filters = %{
      q: String.trim(params["q"] || ""),
      roles: params["role"] |> List.wrap() |> Enum.reject(&(&1 == "")),
      # @@IF departments@@
      departments: params["department"] |> List.wrap() |> Enum.reject(&(&1 == "")),
      # @@END departments@@
      page: max(String.to_integer(to_string(params["page"] || "1")), 1)
    }

    {:noreply, socket |> assign(filters: filters) |> paginate()}
  rescue
    ArgumentError ->
      {:noreply, push_patch(socket, to: members_path(socket.assigns.current_scope, %{}))}
  end

  def handle_event("search", %{"q" => q}, socket) do
    filters = %{socket.assigns.filters | q: q, page: 1}
    {:noreply, push_patch(socket, to: members_path(socket.assigns.current_scope, filters))}
  end

  def handle_event("apply_filters", params, socket) do
    filters = %{
      socket.assigns.filters
      | roles: List.wrap(params["role"]),
        # @@IF departments@@
        departments: List.wrap(params["department"]),
        # @@END departments@@
        page: 1
    }

    {:noreply, push_patch(socket, to: members_path(socket.assigns.current_scope, filters))}
  end

  def handle_event("remove_filter", %{"field" => "q"}, socket),
    do: remove_filter(socket, fn f -> %{f | q: ""} end)

  def handle_event("remove_filter", %{"field" => "role", "value" => value}, socket),
    do: remove_filter(socket, fn f -> %{f | roles: List.delete(f.roles, value)} end)

  def handle_event("clear_filter", %{"field" => "q"}, socket),
    do: remove_filter(socket, fn f -> %{f | q: ""} end)

  def handle_event("clear_filter", %{"field" => "role"}, socket),
    do: remove_filter(socket, fn f -> %{f | roles: []} end)

  # @@IF departments@@
  def handle_event("remove_filter", %{"field" => "department", "value" => value}, socket) do
    id = department_id_for(socket.assigns.department_options, value)
    remove_filter(socket, fn f -> %{f | departments: List.delete(f.departments, id)} end)
  end

  def handle_event("clear_filter", %{"field" => "department"}, socket),
    do: remove_filter(socket, fn f -> %{f | departments: []} end)

  # @@END departments@@
  def handle_event("edit", %{"user-id" => user_id}, socket),
    do: {:noreply, assign(socket, editing: user_id) |> assign_editing()}

  def handle_event("cancel", _params, socket),
    do: {:noreply, assign(socket, editing: nil) |> assign_editing()}

  # @@IF departments@@
  def handle_event("edit_manager", %{"user-id" => user_id}, socket),
    do: {:noreply, assign(socket, managing: user_id) |> assign_managing()}

  def handle_event("cancel_manager", _params, socket),
    do: {:noreply, assign(socket, managing: nil) |> assign_managing()}

  def handle_event("save_manager", %{"user_id" => user_id, "manager_id" => manager_id}, socket) do
    scope = socket.assigns.current_scope

    result =
      if manager_id == "",
        do: Reporting.clear_manager(scope, user_id),
        else: Reporting.set_manager(scope, user_id, manager_id)

    case result do
      {:ok, _member} ->
        {:noreply,
         socket |> put_flash(:info, gettext("Manager saved.")) |> assign(managing: nil) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  # @@END departments@@
  def handle_event("save_roles", %{"user_id" => user_id} = params, socket) do
    case Members.change_roles(socket.assigns.current_scope, user_id, params["roles"] || []) do
      {:ok, _member} ->
        {:noreply,
         socket |> put_flash(:info, gettext("Roles saved.")) |> assign(editing: nil) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("make_owner", %{"user-id" => user_id}, socket) do
    scope = socket.assigns.current_scope

    case Members.transfer_ownership(scope, user_id, transfer_opts(scope)) do
      {:ok, _member} ->
        {:noreply, socket |> put_flash(:info, gettext("Ownership transferred.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("remove", %{"user-id" => user_id}, socket) do
    case Members.remove(socket.assigns.current_scope, user_id) do
      {:ok, _member} ->
        {:noreply, socket |> put_flash(:info, gettext("Member removed.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("leave", _params, socket) do
    case Members.leave(socket.assigns.current_scope) do
      {:ok, _member} ->
        # The page is told through PubSub too; this just gets there first.
        {:noreply,
         socket
         |> put_flash(:info, gettext("You left the workspace."))
         |> push_navigate(to: ~p"/workspaces")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, message(reason))}
    end
  end

  defp load(socket) do
    scope = socket.assigns.current_scope
    custom = Dwarpal.Roles.permission_table(scope.workspace.id)

    roles =
      for name <- Permissions.role_names() ++ Map.keys(custom) do
        grantable? = Permissions.subset?(Permissions.for_roles([name], custom), scope.permissions)
        %{name: name, grantable?: grantable?}
      end

    is_owner = scope.membership != nil and "owner" in scope.membership.roles
    members = Members.list(scope)

    socket
    |> assign(
      members: members,
      unenrolled: unenrolled(scope, members),
      by_id: Map.new(members, &{&1.id, &1}),
      roles: roles,
      is_owner: is_owner
    )
    # @@IF departments@@
    |> assign(
      can_manage_departments: Dwarpal.can?(scope, "departments:manage"),
      manager_ids: Reporting.manager_ids(scope),
      primaries: DepartmentMembers.primaries(scope),
      department_ids: DepartmentMembers.department_ids(scope),
      department_options: for(d <- Departments.list(scope, status: :all), do: {d.name, d.id})
    )
    # @@END departments@@
    |> paginate()
    |> assign_editing()
    # @@IF departments@@
    |> assign_managing()

    # @@END departments@@
  end

  # SE-11, only while the workspace asks for two-factor.
  defp unenrolled(%{workspace: %{two_factor_roles: []}}, _members), do: MapSet.new()

  defp unenrolled(_scope, members),
    do: Dwarpal.TwoFactorPolicy.unenrolled(Enum.map(members, & &1.user_id))

  defp remove_filter(socket, fun) do
    filters = socket.assigns.filters |> fun.() |> Map.put(:page, 1)
    {:noreply, push_patch(socket, to: members_path(socket.assigns.current_scope, filters))}
  end

  defp assign_editing(socket) do
    editing = socket.assigns.editing

    assign(socket,
      editing_member: editing && Enum.find(socket.assigns.members, &(&1.user_id == editing))
    )
  end

  # @@IF departments@@
  # The person whose manager is being changed, and who they could report to:
  # anyone but themselves and the people below them.
  defp assign_managing(socket) do
    %{managing: managing, members: members, current_scope: scope} = socket.assigns
    member = managing && Enum.find(members, &(&1.user_id == managing))

    choices =
      if member do
        below = scope |> Reporting.all_reports(member.user_id) |> MapSet.new(& &1.id)
        Enum.reject(members, &(&1.id == member.id or MapSet.member?(below, &1.id)))
      else
        []
      end

    assign(socket, managing_member: member, manager_choices: choices)
  end

  defp department_names(options, ids),
    do: for(id <- ids, {name, ^id} <- options, do: name)

  defp department_id_for(options, name) do
    case Enum.find(options, fn {n, _id} -> n == name end) do
      {_name, id} -> id
      nil -> name
    end
  end

  # @@END departments@@

  # The members that match the filters, and the page of them to show.
  defp paginate(socket) do
    # @@IF departments@@
    %{q: q, roles: roles, departments: departments, page: page} = socket.assigns.filters
    # @@ELSE departments@@
    # ~ %{q: q, roles: roles, page: page} = socket.assigns.filters
    # @@END departments@@
    needle = String.downcase(q)

    matches =
      Enum.filter(socket.assigns.members, fn m ->
        found? =
          needle == "" or
            String.contains?(String.downcase(m.user.email), needle) or
            String.contains?(String.downcase(m.user.name || ""), needle)

        # @@IF departments@@
        found? and (roles == [] or Enum.any?(m.roles, &(&1 in roles))) and
          (departments == [] or
             Enum.any?(
               Map.get(socket.assigns.department_ids, m.user_id, []),
               &(&1 in departments)
             ))

        # @@ELSE departments@@
        # ~ found? and (roles == [] or Enum.any?(m.roles, &(&1 in roles)))
        # @@END departments@@
      end)

    info = ListParams.paginate(matches, page, @per_page)

    assign(socket,
      visible: info.rows,
      total: info.total,
      info: info,
      filters: %{socket.assigns.filters | page: info.page}
    )
  end

  # @@IF departments@@
  defp filter_count(%{q: q, roles: roles, departments: departments}),
    do: Enum.count([q != "", roles != [], departments != []], & &1)

  # @@ELSE departments@@
  # ~ defp filter_count(%{q: q, roles: roles}),
  # ~ do: Enum.count([q != "", roles != []], & &1)

  # @@END departments@@

  defp members_path(scope, filters) do
    ListParams.path(Workspaces.path(scope.workspace, "/members"), %{
      q: filters[:q],
      role: filters[:roles],
      # @@IF departments@@
      department: filters[:departments],
      # @@END departments@@
      page: filters[:page]
    })
  end

  # What the outgoing owner keeps. The library keeps their other roles by
  # default; it only needs this when "owner" is their only role, so fall back to
  # the most privileged non-owner role (usually admin).
  defp transfer_opts(%{membership: %{roles: roles}}) do
    case roles -- ["owner"] do
      [] -> [outgoing_roles: [most_privileged_non_owner_role()]]
      _ -> []
    end
  end

  defp transfer_opts(_scope), do: []

  defp most_privileged_non_owner_role do
    (Permissions.role_names() -- ["owner"])
    |> Enum.max_by(fn name -> MapSet.size(Permissions.for_roles([name])) end, fn -> "member" end)
  end

  defp message(:last_owner), do: gettext("A workspace needs at least one owner.")
  defp message(:forbidden), do: gettext("You cannot do that.")
  defp message(:roles_required), do: gettext("Pick at least one role.")
  defp message(:personal_workspace), do: gettext("You cannot leave your personal workspace.")
  defp message(:cannot_remove_self), do: gettext("Use Leave workspace to remove yourself.")

  defp message(:cannot_transfer_to_self),
    do: gettext("You are already an owner.")

  defp message(:not_found), do: gettext("That member is no longer in the workspace.")
  defp message(:not_a_member), do: gettext("That person is no longer in the workspace.")
  # @@IF departments@@
  defp message(:self_manager), do: gettext("Nobody can be their own manager.")
  defp message(:cycle), do: gettext("That person already reports to them.")
  # @@END departments@@
  defp message(_), do: gettext("That did not work.")
end
