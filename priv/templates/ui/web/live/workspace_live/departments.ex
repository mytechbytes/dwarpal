defmodule @@WEB_MODULE@@.WorkspaceLive.Departments do
  @moduledoc "The departments of a workspace as a tree, and who reports to whom."
  use @@WEB_MODULE@@, :live_view

  on_mount({Dwarpal.Departments, :require_enabled})

  alias Dwarpal.Workspaces
  alias Dwarpal.Departments
  alias Dwarpal.Departments.Department
  alias Dwarpal.Departments.Members, as: DepartmentMembers
  alias Dwarpal.Departments.Reporting

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Departments")}
          <:subtitle>
            {gettext("How %{workspace} is organised, and who reports to whom.",
              workspace: @current_scope.workspace.name
            )}
          </:subtitle>
          <:actions>
            <@@WEB_MODULE@@.DataTools.export_menu
              scope={@current_scope}
              list="departments"
              path={Workspaces.path(@current_scope.workspace, "/export/departments")}
              query={%{q: @q, status: @status}}
            />
            <.live_component
              module={@@WEB_MODULE@@.ImportDrawer}
              id="import_departments"
              list="departments"
              scope={@current_scope}
              path={Workspaces.path(@current_scope.workspace, "/export/departments")}
            />
            <.link
              :if={@can_manage}
              navigate={Workspaces.path(@current_scope.workspace, "/departments/new")}
              class={button_class("primary")}
              id="new_department_link"
            >
              {gettext("New department")}
            </.link>
          </:actions>
        </.header>

        <div class="space-y-5">
          <.tabs label={gettext("Departments")}>
            <:tab navigate={departments_path(@current_scope, "", %{})} active={@live_action == :index}>
              {gettext("Departments")}
            </:tab>
            <:tab
              navigate={departments_path(@current_scope, "/reporting", %{})}
              active={@live_action == :reporting}
            >
              {gettext("Reporting")}
            </:tab>
          </.tabs>

          <.departments_tab
            :if={@live_action == :index}
            current_scope={@current_scope}
            can_manage={@can_manage}
            q={@q}
            status={@status}
            total={@total}
            rows={@rows}
            counts={@counts}
          />
          <.reporting_tab
            :if={@live_action == :reporting}
            q={@q}
            total={@total}
            rows={@rows}
          />
        </div>
      </div>
    </Layouts.app>
    """
  end

  ## The department tree

  defp departments_tab(assigns) do
    ~H"""
    <div class="space-y-4">
      <div class="flex flex-wrap items-center gap-3">
        <.form
          for={%{}}
          id="department_search"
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
              value={@q}
              placeholder={gettext("Search by name or code")}
              aria-label={gettext("Search departments")}
              phx-debounce="300"
              class={[control_class(), "pl-9"]}
            />
          </div>
        </.form>
        <nav aria-label={gettext("Show")} class="flex gap-1" id="department_status">
          <.link
            :for={{status, label} <- statuses()}
            patch={departments_path(@current_scope, "", %{q: @q, status: status})}
            class={button_class(if(@status == status, do: "primary", else: "outline"), "sm")}
            aria-current={@status == status && "true"}
          >
            {label}
          </.link>
        </nav>
        <span class="flex-1"></span>
        <span class="text-sm text-ink-muted" id="department_count">
          {ngettext("%{count} department", "%{count} departments", @total)}
        </span>
      </div>

      <.empty_state
        :if={@rows == [] and @total == 0 and @q == ""}
        title={gettext("No departments yet")}
      >
        {gettext("Departments are optional. Add one to group people by team, with their own roles.")}
        <.link
          :if={@can_manage}
          navigate={Workspaces.path(@current_scope.workspace, "/departments/new")}
          class={[button_class("primary"), "mt-3"]}
        >
          {gettext("New department")}
        </.link>
      </.empty_state>

      <.empty_state
        :if={@rows == [] and (@total > 0 or @q != "")}
        title={gettext("No departments match")}
      >
        {gettext("Try a different search, or show another status.")}
      </.empty_state>

      <.card :if={@rows != []}>
        <ul id="departments" class="divide-y divide-line">
          <li
            :for={row <- @rows}
            id={"department_#{row.department.id}"}
            class="flex items-center gap-2 py-3"
            style={"padding-left: #{row.depth * 1.5}rem"}
          >
            <button
              :if={row.has_children}
              type="button"
              phx-click="toggle"
              phx-value-id={row.department.id}
              aria-expanded={to_string(row.expanded)}
              aria-label={
                if row.expanded,
                  do: gettext("Collapse %{name}", name: row.department.name),
                  else: gettext("Expand %{name}", name: row.department.name)
              }
              class="inline-flex size-7 shrink-0 cursor-pointer items-center justify-center rounded-full text-ink-muted hover:bg-surface-muted"
            >
              <.icon
                name={if row.expanded, do: "hero-chevron-down", else: "hero-chevron-right"}
                class="size-4"
              />
            </button>
            <span :if={not row.has_children} class="size-7 shrink-0" aria-hidden="true"></span>

            <div class="min-w-0 flex-1">
              <.link
                navigate={
                  Workspaces.path(@current_scope.workspace, "/departments/#{row.department.id}")
                }
                class="truncate font-semibold hover:underline"
              >
                {row.department.name}
              </.link>
              <.badge :if={row.department.code} class="ml-1">{row.department.code}</.badge>
              <.badge :if={row.archived} variant="warning" class="ml-1">{gettext("Archived")}</.badge>
              <p class="text-xs text-ink-muted">
                {ngettext(
                  "%{count} person",
                  "%{count} people",
                  Map.get(@counts, row.department.id, 0)
                )}
              </p>
            </div>

            <.row_actions
              :if={@can_manage}
              id={"department_actions_#{row.department.id}"}
              label={gettext("Actions for %{name}", name: row.department.name)}
            >
              <:action navigate={
                Workspaces.path(@current_scope.workspace, "/departments/#{row.department.id}/edit")
              }>
                {gettext("Edit")}
              </:action>
              <:action
                :if={not row.archived}
                phx-click="archive"
                phx-value-id={row.department.id}
                danger
                data-confirm={
                  gettext("Archive %{name}? Its people stay in it, and it takes no new ones.",
                    name: row.department.name
                  )
                }
              >
                {gettext("Archive")}
              </:action>
              <:action :if={row.archived} phx-click="restore" phx-value-id={row.department.id}>
                {gettext("Restore")}
              </:action>
            </.row_actions>
          </li>
        </ul>
      </.card>
    </div>
    """
  end

  ## Who reports to whom

  defp reporting_tab(assigns) do
    ~H"""
    <div class="space-y-4">
      <div class="flex flex-wrap items-center gap-3">
        <.form
          for={%{}}
          id="reporting_search"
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
              value={@q}
              placeholder={gettext("Search by name or email")}
              aria-label={gettext("Search people")}
              phx-debounce="300"
              class={[control_class(), "pl-9"]}
            />
          </div>
        </.form>
        <span class="flex-1"></span>
        <span class="text-sm text-ink-muted" id="reporting_count">
          {ngettext("%{count} person", "%{count} people", @total)}
        </span>
      </div>

      <.empty_state :if={@rows == []} title={gettext("No one matches")}>
        {gettext("Try a different search.")}
      </.empty_state>

      <.card :if={@rows != []}>
        <ul id="reporting" class="divide-y divide-line">
          <li
            :for={row <- @rows}
            id={"person_#{row.member.user_id}"}
            class="flex items-center gap-2 py-3"
            style={"padding-left: #{row.depth * 1.5}rem"}
          >
            <button
              :if={row.has_reports}
              type="button"
              phx-click="toggle"
              phx-value-id={row.member.id}
              aria-expanded={to_string(row.expanded)}
              aria-label={
                if row.expanded,
                  do: gettext("Hide the reports of %{name}", name: person_name(row.member)),
                  else: gettext("Show the reports of %{name}", name: person_name(row.member))
              }
              class="inline-flex size-7 shrink-0 cursor-pointer items-center justify-center rounded-full text-ink-muted hover:bg-surface-muted"
            >
              <.icon
                name={if row.expanded, do: "hero-chevron-down", else: "hero-chevron-right"}
                class="size-4"
              />
            </button>
            <span :if={not row.has_reports} class="size-7 shrink-0" aria-hidden="true"></span>

            <.avatar name={row.member.user.name} email={Dwarpal.Accounts.User.label(row.member.user)} size="sm" />
            <div class="min-w-0 flex-1">
              <p class="truncate font-semibold">{person_name(row.member)}</p>
              <p :if={row.primary} class="truncate text-xs text-ink-muted">
                {row.primary.department.name} · {row.primary.role.name}
              </p>
              <p :if={is_nil(row.primary)} class="truncate text-xs text-ink-muted">
                {row.member.user.email || row.member.user.contact_email}
              </p>
            </div>
            <.badge :if={row.has_reports}>
              {ngettext("%{count} report", "%{count} reports", row.report_count)}
            </.badge>
          </li>
        </ul>
      </.card>
    </div>
    """
  end

  ## Loading

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     assign(socket,
       can_manage: Dwarpal.can?(scope, "departments:manage"),
       q: "",
       status: :active,
       expanded: nil,
       rows: [],
       total: 0,
       counts: %{}
     )}
  end

  # The search and the status live in the address.
  def handle_params(params, _uri, socket) do
    status = parse_status(params["status"])

    # A different status is a different tree, so start from the default view.
    expanded = if status == socket.assigns.status, do: socket.assigns.expanded

    socket = assign(socket, q: String.trim(params["q"] || ""), status: status, expanded: expanded)

    {:noreply, load(socket)}
  end

  def handle_event("search", %{"q" => q}, socket) do
    {:noreply,
     push_patch(socket,
       to:
         departments_path(socket.assigns.current_scope, tab_path(socket), %{
           q: q,
           status: socket.assigns.status
         })
     )}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    expanded = socket.assigns.expanded || default_expanded(socket)

    expanded =
      if MapSet.member?(expanded, id),
        do: MapSet.delete(expanded, id),
        else: MapSet.put(expanded, id)

    {:noreply, socket |> assign(expanded: expanded) |> load()}
  end

  def handle_event("archive", %{"id" => id}, socket) do
    result = Departments.archive(socket.assigns.current_scope, id)
    {:noreply, socket |> flash(result, gettext("Department archived.")) |> load()}
  end

  def handle_event("restore", %{"id" => id}, socket) do
    result = Departments.restore(socket.assigns.current_scope, id)
    {:noreply, socket |> flash(result, gettext("Department restored.")) |> load()}
  end

  def handle_info({:data_imported, _list}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp flash(socket, {:ok, _}, message), do: put_flash(socket, :info, message)
  defp flash(socket, {:error, reason}, _message), do: put_flash(socket, :error, message(reason))

  defp tab_path(%{assigns: %{live_action: :reporting}}), do: "/reporting"
  defp tab_path(_socket), do: ""

  defp load(%{assigns: %{live_action: :reporting}} = socket), do: load_reporting(socket)
  defp load(socket), do: load_departments(socket)

  defp load_departments(socket) do
    %{current_scope: scope, q: q, status: status} = socket.assigns
    tree = Departments.tree(scope, status: status)
    counts = DepartmentMembers.counts(scope)
    searching? = q != ""

    visible = if searching?, do: prune(tree, String.downcase(q)), else: tree
    expanded = socket.assigns.expanded || default_expanded(tree)

    rows = flatten(visible, expanded, searching?, 0, [])

    assign(socket,
      rows: rows,
      total: count_nodes(tree),
      counts: counts,
      expanded: expanded
    )
  end

  # Top-level departments start open.
  defp default_expanded(%{assigns: %{current_scope: scope, status: status}}),
    do: scope |> Departments.tree(status: status) |> default_expanded()

  defp default_expanded(tree) when is_list(tree),
    do: tree |> Enum.map(& &1.department.id) |> MapSet.new()

  # Keeps the departments that match, and the ones above a match.
  defp prune(tree, q) do
    Enum.flat_map(tree, fn %{department: department, children: children} = node ->
      kept = prune(children, q)

      cond do
        matches?(department, q) -> [%{node | children: children}]
        kept != [] -> [%{node | children: kept}]
        true -> []
      end
    end)
  end

  defp matches?(department, q) do
    String.contains?(String.downcase(department.name), q) or
      String.contains?(String.downcase(department.code || ""), q)
  end

  defp flatten(nodes, expanded, searching?, depth, acc) do
    Enum.reduce(nodes, acc, fn %{department: department, children: children}, acc ->
      open? = searching? or MapSet.member?(expanded, department.id)

      row = %{
        department: department,
        depth: depth,
        has_children: children != [],
        expanded: open? and children != [],
        archived: Department.archived?(department)
      }

      acc = acc ++ [row]
      if open?, do: flatten(children, expanded, searching?, depth + 1, acc), else: acc
    end)
  end

  defp count_nodes(tree),
    do: Enum.reduce(tree, 0, fn node, sum -> sum + 1 + count_nodes(node.children) end)

  ## The reporting list

  defp load_reporting(socket) do
    %{current_scope: scope, q: q} = socket.assigns
    members = Reporting.people(scope)
    primaries = DepartmentMembers.primaries(scope)
    by_manager = Enum.group_by(members, & &1.manager_membership_id)
    ids = MapSet.new(members, & &1.id)

    # People with no manager, or whose manager has left, are at the top.
    roots =
      Enum.filter(members, fn m ->
        is_nil(m.manager_membership_id) or not MapSet.member?(ids, m.manager_membership_id)
      end)

    searching? = q != ""
    matching = if searching?, do: matching_people(members, String.downcase(q)), else: nil
    expanded = socket.assigns.expanded || MapSet.new()

    rows =
      people_rows(
        sort_people(roots),
        by_manager,
        primaries,
        expanded,
        matching,
        searching?,
        0,
        []
      )

    assign(socket,
      rows: rows,
      total: length(members),
      expanded: expanded
    )
  end

  # The people who match the search, and everyone above them.
  defp matching_people(members, q) do
    direct =
      for m <- members, person_matches?(m, q), do: m.id

    above =
      for id <- direct, ancestor <- ancestors(members, id), do: ancestor

    MapSet.new(direct ++ above)
  end

  defp person_matches?(member, q) do
    String.contains?(String.downcase(member.user.name || ""), q) or
      String.contains?(String.downcase(Dwarpal.Accounts.User.label(member.user)), q)
  end

  defp ancestors(members, id) do
    by_id = Map.new(members, &{&1.id, &1})
    do_ancestors(by_id, by_id[id], [])
  end

  defp do_ancestors(_by_id, nil, acc), do: acc

  defp do_ancestors(by_id, member, acc) do
    case by_id[member.manager_membership_id] do
      nil -> acc
      manager -> do_ancestors(by_id, manager, [manager.id | acc])
    end
  end

  defp people_rows(people, by_manager, primaries, expanded, matching, searching?, depth, acc) do
    Enum.reduce(people, acc, fn member, acc ->
      reports = by_manager |> Map.get(member.id, []) |> sort_people()

      visible_reports =
        if matching, do: Enum.filter(reports, &MapSet.member?(matching, &1.id)), else: reports

      if matching && not MapSet.member?(matching, member.id) do
        acc
      else
        open? = searching? or MapSet.member?(expanded, member.id)

        row = %{
          member: member,
          depth: depth,
          primary: primaries[member.user_id],
          has_reports: reports != [],
          report_count: length(reports),
          expanded: open? and reports != []
        }

        acc = acc ++ [row]

        if open?,
          do:
            people_rows(
              visible_reports,
              by_manager,
              primaries,
              expanded,
              matching,
              searching?,
              depth + 1,
              acc
            ),
          else: acc
      end
    end)
  end

  defp sort_people(people),
    do: Enum.sort_by(people, &String.downcase(person_name(&1)))

  defp person_name(member), do: member.user.name || Dwarpal.Accounts.User.label(member.user)

  ## Helpers

  defp statuses do
    [{:active, gettext("Active")}, {:archived, gettext("Archived")}, {:all, gettext("All")}]
  end

  defp parse_status("archived"), do: :archived
  defp parse_status("all"), do: :all
  defp parse_status(_other), do: :active

  defp departments_path(scope, tab, query) do
    query =
      query
      |> Enum.reject(fn {_k, v} -> v in [nil, "", :active] end)
      |> Map.new(fn {k, v} -> {k, to_string(v)} end)

    path = Workspaces.path(scope.workspace, "/departments#{tab}")
    if query == %{}, do: path, else: path <> "?" <> URI.encode_query(query)
  end

  defp message(:forbidden), do: gettext("You cannot manage departments.")
  defp message(:disabled), do: gettext("Departments are turned off.")
  defp message(:not_found), do: gettext("That department no longer exists.")
  defp message(:has_children), do: gettext("Archive or move its departments first.")
  defp message(:archived), do: gettext("Its parent department is archived. Restore that first.")
  defp message(_other), do: gettext("Something went wrong.")
end
