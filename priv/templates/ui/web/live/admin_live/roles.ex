defmodule @@WEB_MODULE@@.AdminLive.Roles do
  @moduledoc """
  Who runs the platform, what every role may do, and whether workspaces may make
  roles of their own. Needs `platform_roles:manage`; the roles themselves are set
  in config.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Admin, Permissions, Roles}
  alias @@WEB_MODULE@@.AppShell
  alias @@WEB_MODULE@@.ListParams

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_roles:manage"}})

  on_mount(
    {Dwarpal.Auth.LiveHooks, {:require_recent_auth, events: ~w(grant revoke), builtin: true}}
  )

  @impl true
  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Roles and permissions")}
        <:subtitle>{gettext("Platform staff, and what each role may do.")}</:subtitle>
        <:actions>
          <@@WEB_MODULE@@.DataTools.export_menu
            scope={@current_scope}
            list="platform_roles"
            path={Dwarpal.Admin.path("/export/roles")}
            query={ListParams.query(@state)}
          />
        </:actions>
      </.header>

      <.card id="platform_staff">
        <:title>{gettext("Platform staff")}</:title>
        <.list_toolbar
          id="staff_search"
          q={@state.q}
          label={gettext("Search staff")}
          placeholder={gettext("Search by email or role")}
        >
          {ngettext("%{count} person", "%{count} people", length(@staff))}
        </.list_toolbar>

        <.table
          id="staff"
          rows={@staff}
          row_id={&"staff_#{&1.id}"}
          sort={@state.sort}
          sort_path={&roles_path(ListParams.query(%{@state | sort: &1}))}
        >
          <:col :let={user} label={gettext("Email")} sort="email">
            <span class="font-medium">{user.email}</span>
          </:col>
          <:col :let={user} label={gettext("Roles")}>
            <span class="flex flex-wrap items-center gap-2">
              <span :for={role <- user.platform_roles} class="inline-flex items-center gap-1">
                <.badge variant="primary">{role}</.badge>
                <button
                  :if={user.id != @current_scope.user.id}
                  type="button"
                  id={"revoke_#{user.id}_#{role}"}
                  phx-click="revoke"
                  phx-value-id={user.id}
                  phx-value-role={role}
                  data-confirm={gettext("Take this role away?")}
                  class={button_class("ghost", "sm")}
                >
                  {gettext("Remove")}
                </button>
              </span>
            </span>
          </:col>
        </.table>

        <form id="grant_role_form" phx-submit="grant" class="flex flex-wrap items-end gap-3">
          <div class="w-72">
            <.input
              id="grant_email"
              name="email"
              value=""
              type="email"
              label={gettext("Email address")}
              required
            />
          </div>
          <div class="w-52">
            <.input
              id="grant_role"
              name="role"
              value=""
              type="select"
              label={gettext("Role")}
              options={Permissions.platform_role_names()}
            />
          </div>
          <.button variant="primary">{gettext("Give role")}</.button>
        </form>
      </.card>

      <.card :if={@workspaces?} id="custom_roles">
        <:title>{gettext("Custom workspace roles")}</:title>
        <div class="flex items-center justify-between gap-6">
          <p class="text-sm text-ink-muted">
            {gettext(
              "Lets people who manage roles in a workspace make their own, from permissions they hold."
            )}
          </p>
          <AppShell.switch
            id="custom_roles_switch"
            checked={@custom_roles?}
            label={gettext("Custom workspace roles")}
            phx-click="toggle_custom_roles"
          />
        </div>
      </.card>

      <.matrix
        :if={@workspaces?}
        id="workspace_matrix"
        title={gettext("Workspace roles")}
        roles={Dwarpal.Config.get(:roles)}
      />
      <.matrix
        id="platform_matrix"
        title={gettext("Platform roles")}
        roles={Dwarpal.Config.get(:platform_roles)}
      />
    </AppShell.admin>
    """
  end

  attr(:id, :string, required: true)
  attr(:title, :string, required: true)
  attr(:roles, :list, required: true)

  defp matrix(assigns) do
    ~H"""
    <.card id={@id}>
      <:title>{@title}</:title>
      <ul class="divide-y divide-line text-sm">
        <li :for={{role, granted} <- @roles} class="flex flex-wrap items-baseline gap-2 py-2">
          <span class="w-40 font-semibold">{role}</span>
          <span :if={granted == :all}>{gettext("Everything")}</span>
          <span :if={granted == []} class="text-ink-muted">{gettext("Nothing of its own")}</span>
          <span :if={is_list(granted)} class="flex flex-wrap gap-1">
            <span
              :for={permission <- granted}
              class="rounded-field bg-surface-muted px-2 font-mono text-xs"
            >
              {permission}
            </span>
          </span>
        </li>
      </ul>
    </.card>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    workspaces? = Dwarpal.Tenancy.workspace_screens?(Dwarpal.Tenancy.configured())

    {:ok,
     socket
     |> assign(page_title: gettext("Roles and permissions"), workspaces?: workspaces?)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(state: ListParams.parse(params, %{})) |> load()}
  end

  @impl true
  def handle_event("search", params, socket) do
    query = ListParams.next_query(socket.assigns.state, :search, params)
    {:noreply, push_patch(socket, to: roles_path(query))}
  end

  def handle_event("grant", %{"email" => email, "role" => role}, socket) do
    result = Admin.grant_role(socket.assigns.current_scope, email, role)
    {:noreply, socket |> answer(result, gettext("Role given.")) |> load()}
  end

  def handle_event("revoke", %{"id" => id, "role" => role}, socket) do
    result = Admin.revoke_role(socket.assigns.current_scope, id, role)
    {:noreply, socket |> answer(result, gettext("Role removed.")) |> load()}
  end

  def handle_event("toggle_custom_roles", _params, socket) do
    scope = socket.assigns.current_scope
    result = Admin.put_setting(scope, "custom_roles.enabled", not Roles.allow_custom?())
    {:noreply, socket |> answer(result, gettext("Saved.")) |> load()}
  end

  defp answer(socket, {:ok, _}, message), do: put_flash(socket, :info, message)
  defp answer(socket, {:error, reason}, _), do: put_flash(socket, :error, error(reason))

  defp error(:user_not_found), do: gettext("No account has that email address.")
  defp error(:unconfirmed), do: gettext("That person has not confirmed their email address.")
  defp error(:own_role), do: gettext("You cannot remove your own role.")
  defp error(_), do: gettext("You are not allowed to do that.")

  defp load(socket) do
    %{current_scope: scope, state: state} = socket.assigns
    needle = String.downcase(state.q)

    staff =
      scope
      |> Admin.list_staff()
      |> Enum.filter(fn user ->
        text = "#{user.email} #{Enum.join(user.platform_roles, " ")}"
        String.contains?(String.downcase(text), needle)
      end)
      |> ListParams.sort_rows(state.sort, %{"email" => & &1.email})

    assign(socket, staff: staff, custom_roles?: Roles.allow_custom?())
  end

  defp roles_path(query), do: ListParams.path(Dwarpal.Admin.path("/roles"), query)
end
