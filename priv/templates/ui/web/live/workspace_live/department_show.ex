defmodule @@WEB_MODULE@@.WorkspaceLive.DepartmentShow do
  @moduledoc "One department: who is in it, and its roles."
  use @@WEB_MODULE@@, :live_view

  on_mount({Dwarpal.Departments, :require_enabled})

  alias @@WEB_MODULE@@.ListParams
  alias Dwarpal.Workspaces
  alias Dwarpal.Departments
  alias Dwarpal.Departments.{Department, Reporting, Role, Roles}
  alias Dwarpal.Departments.Members, as: DepartmentMembers

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {@department.name}
          <.badge :if={@department.code} class="ml-1 align-middle">{@department.code}</.badge>
          <.badge :if={@archived} variant="warning" class="ml-1 align-middle" id="archived_badge">
            {gettext("Archived")}
          </.badge>
          <:subtitle>
            <nav aria-label={gettext("Where this department sits")} id="department_path">
              <.link navigate={departments_path(@current_scope)} class="hover:underline">
                {gettext("Departments")}
              </.link>
              <span :for={parent <- @ancestors}>
                /
                <.link
                  navigate={Workspaces.path(@current_scope.workspace, "/departments/#{parent.id}")}
                  class="hover:underline"
                >
                  {parent.name}
                </.link>
              </span>
            </nav>
          </:subtitle>
          <:actions>
            <@@WEB_MODULE@@.DataTools.export_menu
              scope={@current_scope}
              list="department_members"
              path={Workspaces.path(@current_scope.workspace, "/export/department_members")}
              query={%{department_id: @department.id, sub: if(@descendants, do: "1"), sort: @sort}}
            />
            <.live_component
              module={@@WEB_MODULE@@.ImportDrawer}
              id="import_department_members"
              list="department_members"
              scope={@current_scope}
              path={Workspaces.path(@current_scope.workspace, "/export/department_members")}
              department_id={@department.id}
            />
            <.link
              :if={@can_manage}
              navigate={
                Workspaces.path(@current_scope.workspace, "/departments/#{@department.id}/edit")
              }
              class={button_class(nil)}
              id="edit_department_link"
            >
              {gettext("Edit")}
            </.link>
            <button
              :if={@can_manage and not @archived}
              type="button"
              phx-click="archive"
              id="archive_department"
              class={button_class("danger-soft")}
              data-confirm={
                gettext("Archive %{name}? Its people stay in it, and it takes no new ones.",
                  name: @department.name
                )
              }
            >
              {gettext("Archive")}
            </button>
            <button
              :if={@can_manage and @archived}
              type="button"
              phx-click="restore"
              id="restore_department"
              class={button_class(nil)}
            >
              {gettext("Restore")}
            </button>
          </:actions>
        </.header>

        <.tabs label={gettext("Department")}>
          <:tab
            navigate={show_path(@current_scope, @department, "")}
            active={@live_action == :members}
          >
            {gettext("People")}
          </:tab>
          <:tab
            navigate={show_path(@current_scope, @department, "/roles")}
            active={@live_action == :roles}
          >
            {gettext("Roles")}
          </:tab>
        </.tabs>

        <div :if={@live_action == :members} class="space-y-5">
          <.card :if={@can_manage and not @archived} id="add_member_card">
            <form id="add_member_form" phx-submit="add_member" class="space-y-4">
              <h2 class="text-base font-semibold">{gettext("Add a person")}</h2>
              <p
                :if={@candidates == [] or @roles == []}
                class="text-sm text-ink-muted"
                id="add_member_hint"
              >
                <span :if={@roles == []}>
                  {gettext("Add a role under Roles first.")}
                </span>
                <span :if={@candidates == [] and @roles != []}>
                  {gettext("Everyone in the workspace is already here.")}
                </span>
              </p>
              <div :if={@candidates != [] and @roles != []} class="grid gap-4 sm:grid-cols-2">
                <div>
                  <label for="member_user_id" class={label_class()}>{gettext("Person")}</label>
                  <select id="member_user_id" name="member[user_id]" class={control_class()}>
                    <option :for={m <- @candidates} value={m.user_id}>{person_name(m)}</option>
                  </select>
                </div>
                <div>
                  <label for="member_role_id" class={label_class()}>{gettext("Role")}</label>
                  <select id="member_role_id" name="member[role_id]" class={control_class()}>
                    <option :for={role <- @roles} value={role.id} disabled={full?(role)}>
                      {role_label(role)}
                    </option>
                  </select>
                </div>
              </div>
              <label
                :if={@candidates != [] and @roles != []}
                class="inline-flex items-center gap-2 text-sm"
              >
                <input
                  type="checkbox"
                  name="member[primary]"
                  value="true"
                  class="size-[18px] rounded-[4px] accent-primary"
                />
                {gettext("Make this their primary department")}
              </label>
              <div :if={@candidates != [] and @roles != []} class="flex justify-end">
                <button type="submit" class={button_class("primary")} id="add_member">
                  {gettext("Add")}
                </button>
              </div>
            </form>
          </.card>

          <div class="flex flex-wrap items-center gap-3">
            <.link
              patch={show_path(@current_scope, @department, if(@descendants, do: "", else: "?sub=1"))}
              class={button_class(if(@descendants, do: "primary", else: "outline"), "sm")}
              id="toggle_descendants"
              aria-current={@descendants && "true"}
            >
              {gettext("Include sub-departments")}
            </.link>
            <span class="flex-1"></span>
            <span class="text-sm text-ink-muted" id="people_count">
              {ngettext("%{count} person", "%{count} people", length(@people))}
            </span>
          </div>

          <.empty_state :if={@people == []} title={gettext("No one is here yet")}>
            {gettext("People you add show up here, with their role.")}
          </.empty_state>

          <.table
            :if={@people != []}
            id="people"
            rows={@people}
            row_id={&"person_#{&1.id}"}
            sort={@sort}
            sort_path={&sorted_path(@current_scope, @department, @descendants, &1, @role_sort)}
          >
            <:col :let={person} label={gettext("Person")} sort="name">
              <div class="flex items-center gap-3">
                <.avatar
                  name={person.membership.user.name}
                  email={Dwarpal.Accounts.User.label(person.membership.user)}
                  size="sm"
                />
                <div class="min-w-0">
                  <p class="truncate font-semibold">{person_name(person.membership)}</p>
                  <p class="truncate text-xs text-ink-muted">{person.membership.user.email || person.membership.user.contact_email}</p>
                  <p :if={@descendants} class="text-xs text-ink-muted">{person.department.name}</p>
                </div>
              </div>
            </:col>
            <:col :let={person} label={gettext("Role")}>
              <form
                :if={@can_manage and not @archived and person.department_id == @department.id}
                id={"role_form_#{person.id}"}
                phx-change="change_role"
              >
                <input type="hidden" name="user_id" value={person.membership.user_id} />
                <select
                  name="role_id"
                  aria-label={gettext("Role of %{name}", name: person_name(person.membership))}
                  class={control_class()}
                >
                  <option
                    :for={role <- role_choices(@roles, person)}
                    value={role.id}
                    selected={role.id == person.department_role_id}
                    disabled={full?(role) and role.id != person.department_role_id}
                  >
                    {role_label(role)}
                  </option>
                </select>
              </form>
              <span :if={
                not (@can_manage and not @archived and person.department_id == @department.id)
              }>
                {person.role.name}
              </span>
              <.badge :if={person.is_primary} variant="primary" class="ml-1">
                {gettext("Primary")}
              </.badge>
            </:col>
            <:col :let={person} label={gettext("Manager")} class="max-sm:hidden">
              <span :if={manager(@by_id, person)}>{person_name(manager(@by_id, person))}</span>
              <span :if={is_nil(manager(@by_id, person))} class="text-ink-muted">—</span>
            </:col>
            <:action :let={person}>
              <.row_actions
                :if={@can_manage and person.department_id == @department.id}
                id={"person_actions_#{person.id}"}
                label={gettext("Actions for %{name}", name: person_name(person.membership))}
              >
                <:action
                  :if={not person.is_primary}
                  phx-click="set_primary"
                  phx-value-id={person.membership.user_id}
                >
                  {gettext("Make primary")}
                </:action>
                <:action
                  phx-click="remove_member"
                  phx-value-id={person.membership.user_id}
                  danger
                  data-confirm={
                    gettext("Take %{name} out of %{department}?",
                      name: person_name(person.membership),
                      department: @department.name
                    )
                  }
                >
                  {gettext("Remove")}
                </:action>
              </.row_actions>
            </:action>
          </.table>
        </div>

        <div :if={@live_action == :roles} class="space-y-5">
          <.card id="workspace_roles_card">
            <form id="workspace_roles_form" phx-submit="save_workspace_roles" class="space-y-3">
              <h2 class="text-base font-semibold">{gettext("Workspace roles")}</h2>
              <p class="text-sm text-ink-muted">
                {gettext(
                  "Everyone in this department, and in the departments under it, holds these roles while they belong."
                )}
              </p>
              <div>
                <label :for={name <- @linkable_roles} class="mr-4 inline-flex items-center gap-2">
                  <input
                    type="checkbox"
                    name="roles[]"
                    value={name}
                    checked={name in @department.granted_roles}
                    disabled={not @can_link}
                    class="size-[18px] rounded-[4px] accent-primary"
                  />
                  {name}
                </label>
              </div>
              <.button :if={@can_link} variant="primary">{gettext("Save roles")}</.button>
            </form>
          </.card>

          <.card :if={@can_manage and not @archived} id="role_card">
            <form id="role_form" phx-submit="save_role" class="space-y-4">
              <h2 class="text-base font-semibold">
                {if @editing, do: gettext("Edit role"), else: gettext("New role")}
              </h2>
              <input :if={@editing} type="hidden" name="role[id]" value={@editing.id} />
              <div class="grid gap-4 sm:grid-cols-2">
                <div>
                  <label for="role_name" class={label_class()}>{gettext("Name")}</label>
                  <input
                    id="role_name"
                    type="text"
                    name="role[name]"
                    value={@editing && @editing.name}
                    required
                    class={control_class()}
                  />
                </div>
                <div>
                  <label for="role_max_members" class={label_class()}>
                    {gettext("Most people")}
                  </label>
                  <input
                    id="role_max_members"
                    type="number"
                    min="1"
                    name="role[max_members]"
                    value={@editing && @editing.max_members}
                    placeholder={gettext("No limit")}
                    class={control_class()}
                  />
                </div>
              </div>
              <div class="flex justify-end gap-2">
                <button
                  :if={@editing}
                  type="button"
                  phx-click="cancel_edit"
                  class={button_class(nil)}
                  id="cancel_edit_role"
                >
                  {gettext("Cancel")}
                </button>
                <button type="submit" class={button_class("primary")} id="save_role">
                  {gettext("Save")}
                </button>
              </div>
            </form>
          </.card>

          <.empty_state :if={@all_roles == []} title={gettext("No roles yet")}>
            {gettext("Roles say what people do here, and how many can hold each one.")}
          </.empty_state>

          <.table
            :if={@all_roles != []}
            id="roles"
            rows={ListParams.sort_rows(@all_roles, @role_sort, role_sort_keys())}
            row_id={&"role_#{&1.id}"}
            sort={@role_sort}
            sort_path={&sorted_path(@current_scope, @department, @descendants, @sort, &1)}
          >
            <:col :let={role} label={gettext("Role")} sort="role">
              <span class="font-semibold">{role.name}</span>
              <.badge :if={role_archived?(role)} variant="warning" class="ml-1">
                {gettext("Archived")}
              </.badge>
            </:col>
            <:col :let={role} label={gettext("People")} sort="holders">
              <span :if={role.max_members}>{role.holders} / {role.max_members}</span>
              <span :if={is_nil(role.max_members)}>
                {role.holders} <span class="text-ink-muted">{gettext("(no limit)")}</span>
              </span>
              <.badge :if={full?(role)} class="ml-1">{gettext("Full")}</.badge>
            </:col>
            <:action :let={role}>
              <.row_actions
                :if={@can_manage}
                id={"role_actions_#{role.id}"}
                label={gettext("Actions for %{name}", name: role.name)}
              >
                <:action phx-click="edit_role" phx-value-id={role.id}>{gettext("Edit")}</:action>
                <:action
                  :if={not role_archived?(role)}
                  phx-click="archive_role"
                  phx-value-id={role.id}
                  danger
                  data-confirm={
                    gettext("Archive %{name}? People keep it, and no one new can be given it.",
                      name: role.name
                    )
                  }
                >
                  {gettext("Archive")}
                </:action>
                <:action :if={role_archived?(role)} phx-click="restore_role" phx-value-id={role.id}>
                  {gettext("Restore")}
                </:action>
              </.row_actions>
            </:action>
          </.table>
        </div>
      </div>
    </Layouts.app>
    """
  end

  def mount(%{"id" => id}, _session, socket) do
    scope = socket.assigns.current_scope

    case Departments.get(scope, id) do
      {:ok, department} ->
        {:ok,
         assign(socket,
           department: department,
           can_manage: Dwarpal.can?(scope, "departments:manage"),
           can_link:
             Dwarpal.can?(scope, "departments:manage") and Dwarpal.can?(scope, "members:manage"),
           descendants: false,
           editing: nil
         )
         |> load()}

      {:error, _} ->
        {:ok,
         socket
         |> put_flash(:error, gettext("That department no longer exists."))
         |> push_navigate(to: departments_path(scope))}
    end
  end

  def handle_params(params, _uri, socket) do
    {:noreply,
     socket
     |> assign(
       descendants: params["sub"] == "1",
       sort: ListParams.sort(params),
       role_sort: params["roles_sort"]
     )
     |> load()}
  end

  ## The department

  def handle_event("archive", _params, socket) do
    scope = socket.assigns.current_scope

    case Departments.archive(scope, socket.assigns.department.id) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, gettext("Department archived.")) |> load()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, message(reason))}
    end
  end

  def handle_event("restore", _params, socket) do
    scope = socket.assigns.current_scope

    case Departments.restore(scope, socket.assigns.department.id) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, gettext("Department restored.")) |> load()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, message(reason))}
    end
  end

  def handle_event("save_workspace_roles", params, socket) do
    %{current_scope: scope, department: department} = socket.assigns

    case Departments.set_roles(scope, department.id, params["roles"] || []) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, gettext("Roles saved.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  ## People

  def handle_event("add_member", %{"member" => params}, socket) do
    %{current_scope: scope, department: department} = socket.assigns

    result =
      DepartmentMembers.add(
        scope,
        department.id,
        params["user_id"],
        params["role_id"],
        primary: params["primary"] == "true"
      )

    {:noreply, socket |> flash(result, gettext("Person added.")) |> load()}
  end

  def handle_event("add_member", _params, socket), do: {:noreply, socket}

  def handle_event("change_role", %{"user_id" => user_id, "role_id" => role_id}, socket) do
    %{current_scope: scope, department: department} = socket.assigns
    result = DepartmentMembers.change_role(scope, department.id, user_id, role_id)
    {:noreply, socket |> flash(result, gettext("Role changed.")) |> load()}
  end

  def handle_event("set_primary", %{"id" => user_id}, socket) do
    %{current_scope: scope, department: department} = socket.assigns
    result = DepartmentMembers.set_primary(scope, department.id, user_id)
    {:noreply, socket |> flash(result, gettext("Primary department changed.")) |> load()}
  end

  def handle_event("remove_member", %{"id" => user_id}, socket) do
    %{current_scope: scope, department: department} = socket.assigns
    result = DepartmentMembers.remove(scope, department.id, user_id)
    {:noreply, socket |> flash(result, gettext("Person removed.")) |> load()}
  end

  ## Roles

  def handle_event("save_role", %{"role" => params}, socket) do
    %{current_scope: scope, department: department} = socket.assigns
    attrs = %{"name" => params["name"], "max_members" => blank_to_nil(params["max_members"])}

    result =
      case blank_to_nil(params["id"]) do
        nil -> Roles.create(scope, department.id, attrs)
        id -> Roles.update(scope, id, attrs)
      end

    case result do
      {:ok, _role} ->
        {:noreply,
         socket |> assign(editing: nil) |> put_flash(:info, gettext("Role saved.")) |> load()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, put_flash(socket, :error, changeset_message(changeset))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, message(reason))}
    end
  end

  def handle_event("edit_role", %{"id" => id}, socket) do
    {:noreply, assign(socket, editing: Enum.find(socket.assigns.all_roles, &(&1.id == id)))}
  end

  def handle_event("cancel_edit", _params, socket), do: {:noreply, assign(socket, editing: nil)}

  def handle_event("archive_role", %{"id" => id}, socket) do
    result = Roles.archive(socket.assigns.current_scope, id)
    {:noreply, socket |> flash(result, gettext("Role archived.")) |> load()}
  end

  def handle_event("restore_role", %{"id" => id}, socket) do
    result = Roles.restore(socket.assigns.current_scope, id)
    {:noreply, socket |> flash(result, gettext("Role restored.")) |> load()}
  end

  def handle_info({:data_imported, _list}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp flash(socket, {:ok, _}, text), do: put_flash(socket, :info, text)
  defp flash(socket, {:error, reason}, _text), do: put_flash(socket, :error, message(reason))

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  ## Loading

  defp load(socket) do
    %{current_scope: scope, department: department} = socket.assigns

    case Departments.get(scope, department.id) do
      {:ok, fresh} -> load(socket, fresh)
      {:error, _} -> socket
    end
  end

  defp load(socket, department) do
    scope = socket.assigns.current_scope
    workspace_members = Reporting.people(scope)

    people =
      DepartmentMembers.list(scope, department.id,
        include_descendants: socket.assigns[:descendants] == true
      )

    all_roles = Roles.list(scope, department.id, status: :all)
    inside = MapSet.new(people, & &1.membership_id)

    assign(socket,
      department: department,
      linkable_roles:
        (Dwarpal.Permissions.role_names() ++
           Map.keys(Dwarpal.Roles.permission_table(scope.workspace.id))) -- ["owner"],
      archived: Department.archived?(department),
      ancestors: Departments.ancestors(scope, department.id),
      people:
        ListParams.sort_rows(people, socket.assigns[:sort], %{
          "name" => &person_name(&1.membership)
        }),
      all_roles: all_roles,
      roles: Enum.reject(all_roles, &role_archived?/1),
      by_id: Map.new(workspace_members, &{&1.id, &1}),
      candidates:
        workspace_members
        |> Enum.reject(&MapSet.member?(inside, &1.id))
        |> Enum.sort_by(&String.downcase(person_name(&1)))
    )
  end

  ## Helpers

  # The roles to choose from for someone: the active ones, and the one they
  # hold now even if it has been archived.
  defp role_choices(roles, person) do
    if Enum.any?(roles, &(&1.id == person.department_role_id)),
      do: roles,
      else: roles ++ [%{person.role | holders: nil}]
  end

  defp full?(%{max_members: nil}), do: false
  defp full?(%{max_members: max, holders: holders}) when is_integer(holders), do: holders >= max
  defp full?(_role), do: false

  defp role_label(%{max_members: nil, name: name}), do: name
  defp role_label(%{max_members: max, holders: nil, name: name}), do: "#{name} (#{max})"

  defp role_label(%{max_members: max, holders: holders, name: name}) do
    if holders >= max,
      do: gettext("%{name} (full, %{count} of %{max})", name: name, count: holders, max: max),
      else: "#{name} (#{holders}/#{max})"
  end

  defp role_archived?(role), do: Role.archived?(role)

  defp manager(by_id, person) do
    case by_id[person.membership_id] do
      %{manager_membership_id: id} when not is_nil(id) -> by_id[id]
      _ -> nil
    end
  end

  defp person_name(member), do: member.user.name || Dwarpal.Accounts.User.label(member.user)

  defp show_path(scope, department, suffix),
    do: Workspaces.path(scope.workspace, "/departments/#{department.id}#{suffix}")

  defp sorted_path(scope, department, descendants, sort, role_sort) do
    query = %{"sub" => descendants && "1", "sort" => sort, "roles_sort" => role_sort}
    base = show_path(scope, department, "")
    ListParams.path(base, Map.reject(query, fn {_key, value} -> value == false end))
  end

  defp role_sort_keys, do: %{"role" => & &1.name, "holders" => & &1.holders}

  defp departments_path(scope), do: Workspaces.path(scope.workspace, "/departments")

  defp changeset_message(changeset) do
    case Enum.find(changeset.errors, fn {field, _} -> field in [:name, :max_members] end) do
      {:name, {msg, _}} -> gettext("Name %{error}.", error: msg)
      {:max_members, {msg, _}} -> gettext("The limit %{error}.", error: msg)
      _ -> gettext("That role could not be saved.")
    end
  end

  # Also the answer when the department's workspace roles are beyond the actor's.
  defp message(:forbidden), do: gettext("You cannot do that.")
  defp message(:disabled), do: gettext("Departments are turned off.")
  defp message(:not_found), do: gettext("That no longer exists.")
  defp message(:archived), do: gettext("That department or role is archived.")
  defp message(:has_children), do: gettext("Archive or move its departments first.")
  defp message(:not_a_member), do: gettext("That person is not in this workspace.")
  defp message(:already_member), do: gettext("That person is already in this department.")
  defp message(:role_mismatch), do: gettext("That role belongs to another department.")
  defp message(:role_full), do: gettext("That role is full.")
  defp message(:over_capacity), do: gettext("More people hold that role than the limit allows.")
  defp message(_other), do: gettext("Something went wrong.")
end
