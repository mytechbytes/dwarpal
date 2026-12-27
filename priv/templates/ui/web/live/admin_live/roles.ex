defmodule @@WEB_MODULE@@.AdminLive.Roles do
  @moduledoc """
  Who runs the platform, what every role may do, and whether workspaces may make
  roles of their own. Needs `platform_roles:manage`; the roles themselves are set
  in config.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Admin, Permissions, Roles}
  alias @@WEB_MODULE@@.AppShell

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
      </.header>

      <.card id="platform_staff">
        <:title>{gettext("Platform staff")}</:title>
        <ul class="divide-y divide-line">
          <li
            :for={user <- @staff}
            id={"staff_#{user.id}"}
            class="flex flex-wrap items-center justify-between gap-3 py-2.5"
          >
            <span class="text-sm font-medium">{user.email}</span>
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
          </li>
        </ul>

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
     |> assign(page_title: gettext("Roles and permissions"), workspaces?: workspaces?)
     |> load()}
  end

  @impl true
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
    assign(socket,
      staff: Admin.list_staff(socket.assigns.current_scope),
      custom_roles?: Roles.allow_custom?()
    )
  end
end
