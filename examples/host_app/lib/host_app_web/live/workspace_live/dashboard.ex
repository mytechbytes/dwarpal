defmodule HostAppWeb.WorkspaceLive.Dashboard do
  use HostAppWeb, :live_view

  alias Dwarpal.Workspaces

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
            navigate={Workspaces.path(@current_scope.workspace, "/members")}
            id="members_link"
            class="btn btn-soft"
          >
            Members
          </.link>
          <.app_enabled scope={@current_scope} app="invoices">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/invoices")}
              id="invoices_link"
              class="btn btn-soft"
            >
              Invoices
            </.link>
          </.app_enabled>
          <.app_enabled scope={@current_scope} app="reports">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/reports")}
              id="reports_link"
              class="btn btn-soft"
            >
              Reports
            </.link>
          </.app_enabled>
          <.can scope={@current_scope} permission="apps:manage">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/apps")}
              id="apps_link"
              class="btn btn-soft"
            >
              Apps
            </.link>
          </.can>
          <.can scope={@current_scope} permission="settings:edit">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/settings")}
              id="workspace_settings_link"
              class="btn btn-soft"
            >
              Settings
            </.link>
          </.can>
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
