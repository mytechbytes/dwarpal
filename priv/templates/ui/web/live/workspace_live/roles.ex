defmodule @@WEB_MODULE@@.WorkspaceLive.Roles do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Permissions, Workspaces}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Roles")}
        <:subtitle>
          {gettext("What each role can do in %{workspace}.", workspace: @current_scope.workspace.name)}
        </:subtitle>
        <:actions>
          <.link navigate={Workspaces.path(@current_scope.workspace, "/members")} class="btn btn-soft">
            {gettext("Members")}
          </.link>
        </:actions>
      </.header>

      <.card :for={role <- @roles} id={"role_#{role.name}"}>
        <:title>
          {role.name}
          <.badge :if={role.name in @mine} variant="primary">{gettext("You")}</.badge>
        </:title>
        <p :if={role.permissions == :all} class="text-base-content/70">
          {gettext("Everything, including permissions added later.")}
        </p>
        <p :if={role.permissions == []} class="text-base-content/70">
          {gettext("No special permissions.")}
        </p>
        <ul :if={is_list(role.permissions) and role.permissions != []} class="flex flex-wrap gap-1">
          <li :for={permission <- role.permissions}>
            <.badge>{permission}</.badge>
          </li>
        </ul>
      </.card>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       roles: Permissions.describe(),
       mine: socket.assigns.current_scope.membership.roles
     )}
  end
end
