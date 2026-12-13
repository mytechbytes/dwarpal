defmodule @@WEB_MODULE@@.WorkspaceLive.Members do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Members, Permissions, Workspaces}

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
              class="btn btn-primary"
            >
              {gettext("Invite people")}
            </.link>
          </.can>
          <.link
            navigate={Workspaces.path(@current_scope.workspace, "/roles")}
            id="roles_link"
            class="btn btn-soft"
          >
            {gettext("Roles")}
          </.link>
          <button
            id="leave_workspace"
            phx-click="leave"
            data-confirm={gettext("Leave this workspace?")}
            class="btn btn-soft"
          >
            {gettext("Leave workspace")}
          </button>
        </:actions>
      </.header>

      <ul class="space-y-3">
        <li
          :for={member <- @members}
          id={"member_#{member.user_id}"}
          class="rounded-box border border-base-300 p-4"
        >
          <div class="flex items-center justify-between gap-4">
            <div>
              <p class="font-semibold">{member.user.name || member.user.email}</p>
              <p class="text-sm text-base-content/70">{member.user.email}</p>
              <p class="mt-1 text-sm">
                <.badge :for={role <- member.roles} class="mr-1">{role}</.badge>
              </p>
            </div>

            <.can scope={@current_scope} permission="members:manage">
              <div :if={member.user_id != @current_scope.user.id} class="flex gap-2">
                <button
                  :if={@is_owner and "owner" not in member.roles}
                  phx-click="make_owner"
                  phx-value-user-id={member.user_id}
                  data-confirm={
                    gettext(
                      "Make %{email} an owner and step down? You keep your other roles.",
                      email: member.user.email
                    )
                  }
                  class="btn btn-sm btn-soft"
                >
                  {gettext("Make owner")}
                </button>
                <button
                  phx-click="edit"
                  phx-value-user-id={member.user_id}
                  class="btn btn-sm btn-soft"
                >
                  {gettext("Change roles")}
                </button>
                <button
                  phx-click="remove"
                  phx-value-user-id={member.user_id}
                  data-confirm={gettext("Remove %{email}?", email: member.user.email)}
                  class="btn btn-sm btn-soft btn-error"
                >
                  {gettext("Remove")}
                </button>
              </div>
            </.can>
          </div>

          <form
            :if={@editing == member.user_id}
            id="roles_form"
            phx-submit="save_roles"
            class="mt-3 space-y-2"
          >
            <input type="hidden" name="user_id" value={member.user_id} />
            <label :for={role <- @roles} class="mr-4 inline-flex items-center gap-2">
              <input
                type="checkbox"
                name="roles[]"
                value={role.name}
                checked={role.name in member.roles}
                disabled={not role.grantable?}
                class="checkbox checkbox-sm"
              />
              {role.name}
            </label>
            <div>
              <.button class="btn btn-sm btn-primary">{gettext("Save roles")}</.button>
              <button type="button" phx-click="cancel" class="btn btn-sm btn-ghost">
                {gettext("Cancel")}
              </button>
            </div>
          </form>
        </li>
      </ul>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    {:ok, socket |> assign(editing: nil) |> load()}
  end

  def handle_event("edit", %{"user-id" => user_id}, socket),
    do: {:noreply, assign(socket, editing: user_id)}

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, editing: nil)}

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
    assign(socket, members: Members.list(scope), roles: roles, is_owner: is_owner)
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
  defp message(_), do: gettext("That did not work.")
end
