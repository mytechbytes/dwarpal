defmodule HostAppWeb.WorkspaceLive.Dashboard do
  use HostAppWeb, :live_view

  alias Dwarpal.{Scope, Workspaces}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        <span id="workspace_name">{@current_scope.workspace.name}</span>
        <:subtitle>
          You are {Enum.join(@current_scope.membership.roles, ", ")} here.
        </:subtitle>
        <:actions>
          <.link
            :if={Scope.permitted?(@current_scope, "settings:edit")}
            navigate={Workspaces.path(@current_scope.workspace, "/settings")}
            id="workspace_settings_link"
            class="btn btn-soft"
          >
            Settings
          </.link>
        </:actions>
      </.header>

      <p class="text-base-content/70">
        This is where the workspace's apps go. Everything under
        <code>{Workspaces.path(@current_scope.workspace)}</code>
        belongs to this workspace.
      </p>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket), do: {:ok, socket}
end
