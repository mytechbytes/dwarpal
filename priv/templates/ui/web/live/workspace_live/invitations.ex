defmodule @@WEB_MODULE@@.WorkspaceLive.Invitations do
  use @@WEB_MODULE@@, :live_view

  # Needs members:manage; a user demoted while the page is open is sent away.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "members:manage"}})

  alias Dwarpal.{Invitations, Permissions, Plans, Workspaces}
  alias Dwarpal.Invitations.Invitation
  alias @@WEB_MODULE@@.ListParams

  @per_page 10

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Invitations")}
        <:subtitle>{gettext("Invite people by email. The link works for 7 days.")}</:subtitle>
        <:actions>
          <span id="seat_usage" class="mr-2 self-center text-sm text-ink-muted">
            <%= case @seats do %>
              <% {used, nil} -> %>
                {gettext("%{used} seats used", used: used)}
              <% {used, limit} -> %>
                {gettext("%{used} / %{limit} seats", used: used, limit: limit)}
            <% end %>
          </span>
          <.link
            navigate={Workspaces.path(@current_scope.workspace, "/members")}
            class={button_class("outline")}
          >
            {gettext("Members")}
          </.link>
          <@@WEB_MODULE@@.DataTools.export_menu
            scope={@current_scope}
            list="invitations"
            path={Workspaces.path(@current_scope.workspace, "/export/invitations")}
            query={%{q: @filters.q, sort: @filters.sort, status: @filters.statuses, role: @filters.roles}}
          />
          <.live_component
            module={@@WEB_MODULE@@.ImportDrawer}
            id="import_invitations"
            list="invitations"
            scope={@current_scope}
            path={Workspaces.path(@current_scope.workspace, "/export/invitations")}
          />
          <.button type="button" variant="primary" phx-click={show_drawer("invite_drawer")}>
            <.icon name="hero-plus" class="size-4" />
            {gettext("Invite people")}
          </.button>
        </:actions>
      </.header>

      <div class="flex flex-wrap items-center gap-3">
        <.form
          for={%{}}
          id="invitation_search"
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
              placeholder={gettext("Search by email")}
              aria-label={gettext("Search invitations")}
              phx-debounce="300"
              class={[control_class(), "pl-9"]}
            />
          </div>
        </.form>
        <.filter_button drawer="invitation_filters_drawer" count={filter_count(@filters)} />
        <span class="flex-1"></span>
        <span class="text-sm text-ink-muted">
          {ngettext("%{count} invitation", "%{count} invitations", @info.total)}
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
          :if={@filters.statuses != []}
          label={gettext("Status")}
          field="status"
          values={@filters.statuses}
        />
        <.filter_chip
          :if={@filters.roles != []}
          label={gettext("Role")}
          field="role"
          values={@filters.roles}
        />
        <.link
          patch={invitations_path(@current_scope, %{})}
          class="ml-1 text-xs font-semibold text-primary hover:underline"
        >
          {gettext("Clear all")}
        </.link>
      </div>

      <.empty_state :if={@visible == []} title={gettext("No open invitations")}>
        <span id="no_invitations">{gettext("Invite someone, or change the filters.")}</span>
      </.empty_state>

      <.table
        :if={@visible != []}
        id="invitations"
          sort={@filters.sort}
          sort_path={&invitations_path(@current_scope, %{@filters | sort: &1, page: 1})}
        rows={@visible}
        row_id={&"invitation_#{&1.id}"}
      >
        <:col :let={invitation} label={gettext("Email")} sort="email">
          <span class="font-semibold">{invitation.email}</span>
          <%!-- The Status column is hidden on a phone, so the status sits under the email there. --%>
          <p class="mt-1 sm:hidden">
            <.badge variant={if status(invitation) == :expired, do: "warning", else: "neutral"}>
              {status_label(status(invitation))}
            </.badge>
          </p>
        </:col>
        <:col :let={invitation} label={gettext("Roles")}>
          <.badge :for={role <- invitation.roles} class="mr-1">{role}</.badge>
        </:col>
        <:col :let={invitation} label={gettext("Status")} sort="status" class="max-sm:hidden">
          <.badge variant={if status(invitation) == :expired, do: "warning", else: "neutral"}>
            {status_label(status(invitation))}
          </.badge>
        </:col>
        <:action :let={invitation}>
          <.row_actions
            id={"invitation_actions_#{invitation.id}"}
            label={gettext("Actions for %{email}", email: invitation.email)}
          >
            <:action phx-click="resend" phx-value-id={invitation.id}>
              {gettext("Resend")}
            </:action>
            <:action
              phx-click="revoke"
              phx-value-id={invitation.id}
              danger
              data-confirm={gettext("Cancel the invitation for %{email}?", email: invitation.email)}
            >
              {gettext("Revoke")}
            </:action>
          </.row_actions>
        </:action>
      </.table>

      <.list_footer info={@info} path={&invitations_path(@current_scope, %{@filters | page: &1})} />

      <.drawer id="invite_drawer">
        <:title>{gettext("Invite people")}</:title>
        <form
          id="invite_form"
          phx-submit={JS.push("invite") |> hide_drawer("invite_drawer")}
          class="space-y-4"
        >
          <.input name="email" value={@email} type="email" label={gettext("Email")} required />
          <div>
            <span class={label_class()}>{gettext("Roles")}</span>
            <label :for={role <- @roles} class="mr-4 inline-flex items-center gap-2">
              <input
                type="checkbox"
                name="roles[]"
                value={role.name}
                checked={role.name == "member"}
                disabled={not role.grantable?}
                class="size-[18px] rounded-[4px] accent-primary"
              />
              {role.name}
            </label>
          </div>
          <.button phx-disable-with={gettext("Sending...")} variant="primary">
            {gettext("Send invitation")}
          </.button>
        </form>

        <%!-- A patch closes <details>, which would hide the report. --%>
        <details
          id="bulk_invite"
          open={@bulk_report != nil}
          class="mt-8 border-t border-line pt-4"
        >
          <summary class="cursor-pointer font-semibold">{gettext("Invite many from CSV")}</summary>
          <form id="bulk_invite_form" phx-submit="bulk_invite" class="mt-3 space-y-3">
            <p class="text-sm text-ink-muted">
              {gettext("One per line: email first, then roles. For example")}
              <code phx-no-curly-interpolation>alice@example.com,member</code>
            </p>
            <textarea
              name="csv"
              rows="5"
              class={[control_class(), "!h-auto py-2 font-mono"]}
              placeholder="alice@example.com,member&#10;bob@example.com,manager,viewer"
            ></textarea>
            <.button phx-disable-with={gettext("Sending...")}>
              {gettext("Send bulk invitations")}
            </.button>
          </form>

          <div :if={@bulk_report} id="bulk_report" class="mt-3 rounded-card border border-line p-3">
            <p id="bulk_sent" class="font-semibold">
              {gettext("Sent %{n} invitation(s).", n: @bulk_report.sent)}
            </p>
            <ul :if={@bulk_report.failed != []} id="bulk_failures" class="mt-1 text-sm text-danger">
              <li :for={f <- @bulk_report.failed}>
                {gettext("Line %{line}: %{email} — %{reason}",
                  line: f.line,
                  email: f.email,
                  reason: message(f.reason)
                )}
              </li>
            </ul>
          </div>
        </details>
      </.drawer>

      <.drawer id="invitation_filters_drawer">
        <:title>{gettext("Filters")}</:title>
        <form id="invitation_filters" phx-submit="apply_filters" class="space-y-5">
          <.choice_group
            name="status[]"
            label={gettext("Status")}
            multiple
            options={[{gettext("pending"), "pending"}, {gettext("expired"), "expired"}]}
            selected={@filters.statuses}
          />
          <.choice_group
            name="role[]"
            label={gettext("Role")}
            multiple
            options={Enum.map(@roles, & &1.name)}
            selected={@filters.roles}
          />
          <div class="flex items-center justify-between border-t border-line pt-4">
            <.link
              patch={invitations_path(@current_scope, %{})}
              phx-click={hide_drawer("invitation_filters_drawer")}
              class="text-sm font-semibold text-primary hover:underline"
            >
              {gettext("Reset all")}
            </.link>
            <.button variant="primary" phx-click={hide_drawer("invitation_filters_drawer")}>
              {gettext("Apply filters")}
            </.button>
          </div>
        </form>
      </.drawer>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    roles =
      for name <- Permissions.role_names() do
        %{
          name: name,
          grantable?: Permissions.subset?(Permissions.for_roles([name]), scope.permissions)
        }
      end

    {:ok,
     socket
     |> assign(
       roles: roles,
       email: "",
       bulk_report: nil,
       filters: %{q: "", statuses: [], roles: [], page: 1, sort: nil}
     )
     |> load()}
  end

  # Filters and the page are in the address.
  def handle_params(params, _uri, socket) do
    filters = %{
      q: String.trim(params["q"] || ""),
      statuses: ListParams.list(params["status"]),
      roles: ListParams.list(params["role"]),
      sort: ListParams.sort(params),
      page: ListParams.page(params)
    }

    {:noreply, socket |> assign(filters: filters) |> paginate()}
  end

  def handle_event("search", %{"q" => q}, socket),
    do: patch(socket, %{socket.assigns.filters | q: q})

  def handle_event("apply_filters", params, socket) do
    filters = %{
      socket.assigns.filters
      | statuses: ListParams.list(params["status"]),
        roles: ListParams.list(params["role"])
    }

    patch(socket, filters)
  end

  def handle_event(event, %{"field" => field} = params, socket)
      when event in ["remove_filter", "clear_filter"] and field in ["q", "status", "role"] do
    filters = socket.assigns.filters

    filters =
      case {field, event} do
        {"q", _} -> %{filters | q: ""}
        {"status", "clear_filter"} -> %{filters | statuses: []}
        {"role", "clear_filter"} -> %{filters | roles: []}
        {"status", _} -> %{filters | statuses: List.delete(filters.statuses, params["value"])}
        {"role", _} -> %{filters | roles: List.delete(filters.roles, params["value"])}
      end

    patch(socket, filters)
  end

  def handle_event("invite", %{"email" => email} = params, socket) do
    case Invitations.invite(
           socket.assigns.current_scope,
           email,
           params["roles"] || [],
           &invite_url/1
         ) do
      {:ok, _invitation} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Invitation sent to %{email}.", email: String.trim(email)))
         |> assign(email: "")
         |> load()}

      {:error, reason} ->
        {:noreply, socket |> assign(email: email) |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("bulk_invite", %{"csv" => csv}, socket) do
    case Invitations.bulk_invite(socket.assigns.current_scope, csv, &invite_url/1) do
      {:ok, results} ->
        sent = Enum.count(results, &match?({:ok, _}, &1.result))

        failed =
          for %{line: line, email: email, result: {:error, reason}} <- results,
              do: %{line: line, email: email, reason: reason}

        {:noreply, socket |> assign(bulk_report: %{sent: sent, failed: failed}) |> load()}

      {:error, reason} ->
        {:noreply, socket |> assign(bulk_report: nil) |> put_flash(:error, bulk_message(reason))}
    end
  end

  def handle_event("resend", %{"id" => id}, socket) do
    case Invitations.resend(socket.assigns.current_scope, id, &invite_url/1) do
      {:ok, invitation} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext("Invitation sent again to %{email}.", email: invitation.email)
         )
         |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    case Invitations.revoke(socket.assigns.current_scope, id) do
      {:ok, _invitation} ->
        {:noreply, socket |> put_flash(:info, gettext("Invitation cancelled.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_info({:data_imported, _list}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp load(socket) do
    scope = socket.assigns.current_scope
    socket = assign(socket, seats: Plans.seat_usage(scope))

    case Invitations.list(scope) do
      {:ok, invitations} -> socket |> assign(invitations: invitations) |> paginate()
      {:error, _} -> socket |> assign(invitations: []) |> paginate()
    end
  end

  defp patch(socket, filters) do
    {:noreply,
     push_patch(socket,
       to: invitations_path(socket.assigns.current_scope, %{filters | page: 1})
     )}
  end

  defp sort_keys do
    %{
      "email" => & &1.email,
      "status" => &to_string(status(&1))
    }
  end

  @doc false
  # The invitations that match the filters, in order. The export filters the same way.
  def matching(invitations, %{q: q, statuses: statuses, roles: roles, sort: sort}) do
    needle = String.downcase(q)

    invitations
    |> Enum.filter(fn i ->
      (needle == "" or String.contains?(String.downcase(i.email), needle)) and
        (statuses == [] or to_string(status(i)) in statuses) and
        (roles == [] or Enum.any?(i.roles, &(&1 in roles)))
    end)
    |> ListParams.sort_rows(sort, sort_keys())
  end

  defp paginate(socket) do
    filters = socket.assigns.filters

    info =
      ListParams.paginate(
        matching(socket.assigns[:invitations] || [], filters),
        filters.page,
        @per_page
      )

    assign(socket,
      visible: info.rows,
      info: info,
      filters: %{socket.assigns.filters | page: info.page}
    )
  end

  defp filter_count(%{q: q, statuses: statuses, roles: roles}),
    do: Enum.count([q != "", statuses != [], roles != []], & &1)

  defp invitations_path(scope, filters) do
    ListParams.path(Workspaces.path(scope.workspace, "/invitations"), %{
      q: filters[:q],
      sort: filters[:sort],
      status: filters[:statuses],
      role: filters[:roles],
      page: filters[:page]
    })
  end

  defp status(invitation), do: Invitation.status(invitation)

  defp status_label(:pending), do: gettext("pending")
  defp status_label(:expired), do: gettext("expired")
  defp status_label(other), do: to_string(other)

  defp invite_url(token), do: url(~p"/invitations/#{token}")

  defp message(:invalid_email), do: gettext("Enter a valid email address.")
  defp message(:already_member), do: gettext("That person is already in this workspace.")
  defp message(:roles_required), do: gettext("Pick at least one role.")
  defp message(:unknown_role), do: gettext("Unknown role.")
  defp message(:duplicate), do: gettext("A duplicate of an earlier row.")
  defp message(:forbidden), do: gettext("You cannot invite with those roles.")
  defp message(:not_found), do: gettext("That invitation is no longer open.")

  defp message(:seat_limit),
    do: gettext("This workspace has no seats left on its plan. Remove a member or upgrade.")

  defp message({:rate_limited, seconds}),
    do:
      gettext("You are sending invitations too fast. Try again in %{seconds} seconds.",
        seconds: seconds
      )

  defp message({:delivery_failed, _}), do: gettext("The email could not be sent. Try Resend.")
  defp message(_), do: gettext("That did not work.")

  defp bulk_message(:no_rows), do: gettext("Add at least one row.")

  defp bulk_message({:too_many_rows, max}),
    do: gettext("Too many rows. The most allowed is %{max}.", max: max)

  defp bulk_message(other), do: message(other)
end
