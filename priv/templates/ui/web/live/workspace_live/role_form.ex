defmodule @@WEB_MODULE@@.WorkspaceLive.RoleForm do
  @moduledoc "The page to create a custom role or change what one grants."
  use @@WEB_MODULE@@, :live_view

  # Needs roles:manage; a user demoted while the page is open is sent away.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "roles:manage"}})

  alias Dwarpal.{Roles, Workspaces}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-2xl space-y-5">
        <.header>
          {if @live_action == :new, do: gettext("New role"), else: gettext("Edit role")}
          <:subtitle>
            {gettext("A role can grant only permissions you hold.")}
          </:subtitle>
          <:actions>
            <.link navigate={roles_path(@current_scope)} class={button_class(nil)}>
              {gettext("Back to roles")}
            </.link>
          </:actions>
        </.header>

        <.card>
          <form id="role_form" phx-submit="save" class="space-y-5">
            <.input
              :if={@live_action == :new}
              field={@form[:name]}
              type="text"
              label={gettext("Name")}
              required
              phx-mounted={JS.focus()}
            />
            <p :if={@live_action == :edit} class="text-sm">
              <span class="font-semibold">{gettext("Name")}:</span> {@form[:name].value}
            </p>

            <fieldset class="space-y-4">
              <legend class={label_class()}>{gettext("Permissions")}</legend>
              <p :if={@groups == []} class="text-sm text-ink-muted">
                {gettext("You hold no permissions that a role could grant.")}
              </p>
              <div :for={{group, permissions} <- @groups} class="space-y-2">
                <p class="text-xs font-semibold uppercase tracking-wide text-ink-muted">{group}</p>
                <div class="flex flex-wrap gap-x-5 gap-y-2">
                  <label
                    :for={permission <- permissions}
                    class="inline-flex items-center gap-2 text-sm"
                  >
                    <input
                      type="checkbox"
                      name="role[permissions][]"
                      value={permission}
                      checked={permission in @selected}
                      class="size-[18px] rounded-[4px] accent-primary"
                    />
                    {permission}
                  </label>
                </div>
              </div>
            </fieldset>

            <div class="flex gap-2 border-t border-line pt-4">
              <.button variant="primary" phx-disable-with={gettext("Saving...")}>
                {if @live_action == :new, do: gettext("Create role"), else: gettext("Save")}
              </.button>
              <.link navigate={roles_path(@current_scope)} class={button_class("outline")}>
                {gettext("Cancel")}
              </.link>
            </div>
          </form>
        </.card>
      </div>
    </Layouts.app>
    """
  end

  def mount(params, _session, socket) do
    scope = socket.assigns.current_scope

    with true <- Roles.allow_custom?(),
         {:ok, role} <- fetch(socket.assigns.live_action, scope, params) do
      grantable = Roles.grantable_permissions(scope)

      {:ok,
       socket
       |> assign(role: role, selected: role.permissions, groups: group(grantable))
       |> assign(:form, to_form(%{"name" => role.name}, as: :role))}
    else
      _ ->
        {:ok,
         socket
         |> put_flash(:error, gettext("That role no longer exists."))
         |> push_navigate(to: roles_path(scope))}
    end
  end

  def handle_event("save", %{"role" => params}, socket) do
    scope = socket.assigns.current_scope
    permissions = List.wrap(params["permissions"])

    result =
      case socket.assigns.live_action do
        :new ->
          Roles.create(scope, %{"name" => params["name"] || "", "permissions" => permissions})

        :edit ->
          Roles.update(scope, socket.assigns.role.id, %{"permissions" => permissions})
      end

    case result do
      {:ok, _role} ->
        {:noreply,
         socket
         |> put_flash(:info, saved_message(socket.assigns.live_action))
         |> push_navigate(to: roles_path(scope))}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(selected: permissions)
         |> assign(
           :form,
           to_form(%{"name" => params["name"] || socket.assigns.role.name}, as: :role)
         )
         |> put_flash(:error, message(reason))}
    end
  end

  defp fetch(:new, _scope, _params), do: {:ok, %{id: nil, name: "", permissions: []}}

  defp fetch(:edit, scope, %{"id" => id}) do
    case Enum.find(Roles.list(scope), &(&1.id == id)) do
      nil -> :error
      role -> {:ok, role}
    end
  end

  # "invoice:read" and "invoice:write" sit under "invoice".
  defp group(permissions) do
    permissions
    |> Enum.group_by(&(&1 |> String.split(":", parts: 2) |> hd()))
    |> Enum.sort_by(&elem(&1, 0))
  end

  defp saved_message(:new), do: gettext("Role created.")
  defp saved_message(:edit), do: gettext("Role saved.")

  defp roles_path(scope), do: Workspaces.path(scope.workspace, "/roles")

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
