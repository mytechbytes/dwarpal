defmodule @@WEB_MODULE@@.AdminLive.Users do
  use @@WEB_MODULE@@, :live_view

  alias @@WEB_MODULE@@.AppShell

  alias Dwarpal.{Accounts, Admin, Impersonation}
  alias @@WEB_MODULE@@.ListParams

  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Users")}
          <:subtitle>{gettext("Search accounts across the platform.")}</:subtitle>
          <:actions>
            <@@WEB_MODULE@@.DataTools.export_menu
              scope={@current_scope}
              list="platform_users"
              path={Dwarpal.Admin.path("/export/users")}
              query={%{q: @q, status: @statuses, sort: @sort}}
            />
          </:actions>
        </.header>

        <div class="flex flex-wrap items-center gap-3">
          <.form
            for={@form}
            id="user_search_form"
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
                placeholder={gettext("Search by email or name")}
                aria-label={gettext("Search users")}
                phx-debounce="300"
                class={[control_class(), "pl-9"]}
              />
            </div>
          </.form>
          <.filter_button drawer="user_filters_drawer" count={length(@statuses)} />
          <span class="flex-1"></span>
          <span class="text-sm text-ink-muted">
            {ngettext("%{count} user", "%{count} users", @info.total)}
          </span>
        </div>

        <div :if={@statuses != []} id="applied_filters" class="flex flex-wrap items-center gap-1.5">
          <.filter_chip label={gettext("Status")} field="status" values={@statuses} />
          <.link
            patch={users_path(%{"q" => @q})}
            class="ml-1 text-xs font-semibold text-primary hover:underline"
          >
            {gettext("Clear all")}
          </.link>
        </div>

        <div :if={@users == []} class="text-sm text-ink-faint" id="no_users">
          {gettext("No users match.")}
        </div>

        <.table
          :if={@users != []}
          id="user_list"
          rows={@users}
          row_id={&"user_#{&1.id}"}
          sort={@sort}
          sort_path={&users_path(%{"q" => @q, "status" => @statuses, "sort" => &1})}
        >
          <:col :let={user} label={gettext("Email")} sort="email">
            <p class="font-medium">{Dwarpal.Accounts.User.label(user)}</p>
          </:col>
          <:col :let={user} label={gettext("Name")} sort="name" class="max-sm:hidden">
            {user.name}
          </:col>
          <:col :let={user} label={gettext("Joined")} sort="inserted_at" class="max-sm:hidden">
            {Calendar.strftime(user.inserted_at, "%d %b %Y")}
          </:col>
          <:col :let={user} label={gettext("Status")}>
            <.badge :if={Accounts.suspended?(user)} variant="error" id={"suspended_#{user.id}"}>
              {gettext("Suspended")}
            </.badge>
            <.badge :if={Accounts.locked?(user)} variant="warning">{gettext("Locked")}</.badge>
          </:col>
          <:col :let={user} label={gettext("Actions")}>
            <div :if={@can_manage} class="flex flex-wrap gap-2">
              <.button
                :if={user.id != @current_scope.user.id and not Accounts.suspended?(user)}
                phx-click="suspend"
                phx-value-id={user.id}
                variant="danger-soft"
                size="sm"
                id={"suspend_#{user.id}"}
                data-confirm={
                  gettext("Suspend this account? They will be signed out and cannot sign in.")
                }
              >
                {gettext("Suspend")}
              </.button>
              <.button
                :if={Accounts.suspended?(user)}
                phx-click="unsuspend"
                phx-value-id={user.id}
                size="sm"
                id={"unsuspend_#{user.id}"}
              >
                {gettext("Lift suspension")}
              </.button>
              <.button
                phx-click="reset"
                phx-value-id={user.id}
                size="sm"
                id={"reset_#{user.id}"}
                data-confirm={gettext("Sign this user out everywhere and clear any lockout?")}
              >
                {gettext("Reset sign-in")}
              </.button>
              <.form
                :if={@can_impersonate and not Accounts.suspended?(user)}
                for={@impersonate_form}
                action={~p"/impersonate/#{user.id}"}
                method="post"
                class="inline"
              >
                <.button size="sm" id={"impersonate_#{user.id}"}>
                  {gettext("Impersonate")}
                </.button>
              </.form>
            </div>
          </:col>
        </.table>

        <.list_footer
          info={@info}
          path={&users_path(%{"q" => @q, "status" => @statuses, "page" => &1})}
        />
      </div>

      <.drawer id="user_filters_drawer">
        <:title>{gettext("Filters")}</:title>
        <form id="user_filters" phx-submit="apply_filters">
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
              patch={users_path(%{"q" => @q})}
              phx-click={hide_drawer("user_filters_drawer")}
              class="text-sm font-semibold text-primary hover:underline"
            >
              {gettext("Reset all")}
            </.link>
            <.button variant="primary" phx-click={hide_drawer("user_filters_drawer")}>
              {gettext("Apply filters")}
            </.button>
          </div>
        </form>
      </.drawer>
    </AppShell.admin>
    """
  end

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_users:read"}})

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(
       status_options: [{gettext("Suspended"), "suspended"}, {gettext("Locked"), "locked"}],
       impersonate_form: to_form(%{}, as: "impersonate"),
       show_workspaces: Dwarpal.Tenancy.workspace_screens?(Dwarpal.Tenancy.current()),
       can_manage: Dwarpal.platform_can?(scope, "platform_users:manage"),
       show_features:
         Dwarpal.Features.flags() != [] and
           Dwarpal.platform_can?(scope, "platform_features:manage"),
       can_impersonate:
         Impersonation.enabled?() and
           Dwarpal.platform_can?(scope, Impersonation.permission())
     )}
  end

  @per_page 20
  @status_values ~w(suspended locked)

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
           users_path(%{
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
           users_path(%{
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
         users_path(%{
           "q" => socket.assigns.q,
           "status" => statuses,
           "sort" => socket.assigns.sort
         })
     )}
  end

  def handle_event("suspend", %{"id" => id}, socket),
    do: {:noreply, act(socket, :suspend_user, id)}

  def handle_event("unsuspend", %{"id" => id}, socket),
    do: {:noreply, act(socket, :unsuspend_user, id)}

  def handle_event("reset", %{"id" => id}, socket),
    do: {:noreply, act(socket, :reset_sign_in, id)}

  defp act(socket, fun, id) do
    case apply(Admin, fun, [socket.assigns.current_scope, id]) do
      {:ok, _user} ->
        socket |> put_flash(:info, gettext("Done.")) |> load()

      {:error, :forbidden} ->
        put_flash(socket, :error, gettext("You are not allowed to do that."))

      {:error, _} ->
        put_flash(socket, :error, gettext("That user could not be found."))
    end
  end

  defp load(socket) do
    %{q: q, statuses: statuses, page: page, sort: sort, current_scope: scope} =
      socket.assigns

    total = Admin.count_users(scope, q, status: statuses)
    info = ListParams.window(total, page, @per_page)

    users =
      Admin.search_users(scope, q,
        status: statuses,
        sort: sort,
        limit: @per_page,
        offset: info.offset
      )

    assign(socket, users: users, info: Map.put(info, :rows, users))
  end

  defp users_path(query), do: ListParams.path(Dwarpal.Admin.path("/users"), query)
end
