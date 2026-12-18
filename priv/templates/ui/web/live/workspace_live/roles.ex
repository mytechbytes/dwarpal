defmodule @@WEB_MODULE@@.WorkspaceLive.Roles do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Permissions, Roles, Workspaces}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Roles")}
        <:subtitle>
          {gettext("What each role can do in %{workspace}.", workspace: @current_scope.workspace.name)}
        </:subtitle>
        <:actions>
          <.link
            navigate={Workspaces.path(@current_scope.workspace, "/members")}
            class={button_class(nil)}
          >
            {gettext("Members")}
          </.link>
        </:actions>
      </.header>

      <.card :for={role <- @config_roles} id={"role_#{role.name}"}>
        <:title>
          {role.name}
          <.badge :if={role.name in @mine} variant="primary">{gettext("You")}</.badge>
        </:title>
        <p :if={role.permissions == :all} class="text-ink-muted">
          {gettext("Everything, including permissions added later.")}
        </p>
        <p :if={role.permissions == []} class="text-ink-muted">
          {gettext("No special permissions.")}
        </p>
        <ul :if={is_list(role.permissions) and role.permissions != []} class="flex flex-wrap gap-1">
          <li :for={permission <- role.permissions}>
            <.badge>{permission}</.badge>
          </li>
        </ul>
      </.card>

      <section :if={@show_custom} class="mt-8">
        <h2 class="text-lg font-semibold">{gettext("Custom roles")}</h2>
        <p class="text-ink-muted">
          {gettext("Roles this workspace defined. They may grant only permissions you hold.")}
        </p>

        <.card :for={role <- @custom_roles} id={"custom_role_#{role.id}"} class="mt-4">
          <:title>
            {role.name}
            <.badge :if={role.name in @mine} variant="primary">{gettext("You")}</.badge>
          </:title>

          <form :if={@can_manage} id={"edit_role_#{role.id}"} phx-submit="update_role">
            <input type="hidden" name="role_id" value={role.id} />
            <div class="flex flex-wrap gap-x-4 gap-y-2">
              <label
                :for={permission <- @grantable}
                class="inline-flex items-center gap-2"
              >
                <input
                  type="checkbox"
                  name="permissions[]"
                  value={permission}
                  checked={permission in role.permissions}
                  class="size-[18px] rounded-[4px] accent-primary"
                />
                {permission}
              </label>
            </div>
            <div class="mt-3 flex gap-2">
              <.button variant="primary" size="sm">{gettext("Save")}</.button>
              <button
                type="button"
                class={button_class("danger-soft", "sm")}
                phx-click="delete_role"
                phx-value-id={role.id}
                data-confirm={
                  gettext("Delete the %{name} role? Members keep their other roles.", name: role.name)
                }
              >
                {gettext("Delete")}
              </button>
            </div>
          </form>

          <ul :if={not @can_manage} class="flex flex-wrap gap-1">
            <li :if={role.permissions == []} class="text-ink-muted">
              {gettext("No special permissions.")}
            </li>
            <li :for={permission <- role.permissions}>
              <.badge>{permission}</.badge>
            </li>
          </ul>
        </.card>

        <.card :if={@can_manage} id="new_role" class="mt-4">
          <:title>{gettext("New role")}</:title>
          <form id="new_role_form" phx-submit="create_role">
            <.input field={@form[:name]} type="text" label={gettext("Name")} />
            <p class="mt-2 text-sm text-ink-muted">{gettext("Permissions")}</p>
            <div class="mt-1 flex flex-wrap gap-x-4 gap-y-2">
              <label :for={permission <- @grantable} class="inline-flex items-center gap-2">
                <input
                  type="checkbox"
                  name="role[permissions][]"
                  value={permission}
                  class="size-[18px] rounded-[4px] accent-primary"
                />
                {permission}
              </label>
            </div>
            <div class="mt-3">
              <.button variant="primary" size="sm">{gettext("Create role")}</.button>
            </div>
          </form>
        </.card>
      </section>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    {:ok, load(socket)}
  end

  def handle_event("create_role", %{"role" => params}, socket) do
    attrs = %{"name" => params["name"] || "", "permissions" => params["permissions"] || []}

    case Roles.create(socket.assigns.current_scope, attrs) do
      {:ok, _role} ->
        {:noreply, socket |> put_flash(:info, gettext("Role created.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("update_role", %{"role_id" => id} = params, socket) do
    case Roles.update(socket.assigns.current_scope, id, %{
           "permissions" => params["permissions"] || []
         }) do
      {:ok, _role} ->
        {:noreply, socket |> put_flash(:info, gettext("Role saved.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("delete_role", %{"id" => id}, socket) do
    case Roles.delete(socket.assigns.current_scope, id) do
      {:ok, _role} ->
        {:noreply, socket |> put_flash(:info, gettext("Role deleted.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  defp load(socket) do
    scope = socket.assigns.current_scope
    show_custom = Roles.allow_custom?()
    can_manage = show_custom and Dwarpal.can?(scope, "roles:manage")

    socket
    |> assign(
      config_roles: Permissions.describe(),
      custom_roles: if(show_custom, do: Roles.list(scope), else: []),
      grantable: if(can_manage, do: Roles.grantable_permissions(scope), else: []),
      show_custom: show_custom,
      can_manage: can_manage,
      mine: scope.membership.roles
    )
    |> assign(:form, to_form(%{"name" => "", "permissions" => []}, as: :role))
  end

  defp message(:beyond_reach), do: gettext("A role can only grant permissions you hold.")
  defp message(:reserved), do: gettext("That name is a built-in role.")
  defp message(:forbidden), do: gettext("You cannot manage roles.")
  defp message(:disabled), do: gettext("Custom roles are turned off.")
  defp message(:not_found), do: gettext("That role no longer exists.")

  defp message(%Ecto.Changeset{} = changeset) do
    case changeset.errors[:name] do
      {msg, _} -> gettext("Name %{error}.", error: msg)
      _ -> gettext("That role could not be saved.")
    end
  end

  defp message(_other), do: gettext("Something went wrong.")
end
