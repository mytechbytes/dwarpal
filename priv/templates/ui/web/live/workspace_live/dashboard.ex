defmodule @@WEB_MODULE@@.WorkspaceLive.Dashboard do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Apps, Workspaces}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        <span id="workspace_name">{@current_scope.workspace.name}</span>
        <:subtitle>
          {gettext("You are %{roles} here.",
            roles: Enum.join(@current_scope.membership.roles, ", ")
          )}
        </:subtitle>
        <:actions>
          <.link
            navigate={Workspaces.path(@current_scope.workspace, "/members")}
            id="members_link"
            class="btn btn-soft"
          >
            {gettext("Members")}
          </.link>
          <%!-- Each app that is on gets a link to /w/:slug/<app id>. Point your
                routes there, or change the link to suit. --%>
          <.link
            :for={app <- enabled_apps(@current_scope)}
            navigate={Workspaces.path(@current_scope.workspace, "/#{app.id}")}
            id={"#{app.id}_link"}
            class="btn btn-soft"
          >
            {app.name}
          </.link>
          <.can scope={@current_scope} permission="apps:manage">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/apps")}
              id="apps_link"
              class="btn btn-soft"
            >
              {gettext("Apps")}
            </.link>
          </.can>
          <.can scope={@current_scope} permission="audit:read">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/audit")}
              id="workspace_audit_link"
              class="btn btn-soft"
            >
              {gettext("Audit log")}
            </.link>
          </.can>
          <.can :if={Dwarpal.Sso.enabled?()} scope={@current_scope} permission="settings:edit">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/sso")}
              id="workspace_sso_link"
              class="btn btn-soft"
            >
              {gettext("SSO")}
            </.link>
          </.can>
          <.can scope={@current_scope} permission="settings:edit">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/settings")}
              id="workspace_settings_link"
              class="btn btn-soft"
            >
              {gettext("Settings")}
            </.link>
          </.can>
        </:actions>
      </.header>

      <p class="text-base-content/70">
        {gettext("This is where the workspace's apps go. Everything under")}
        <code>{Workspaces.path(@current_scope.workspace)}</code>
        {gettext("belongs to this workspace.")}
      </p>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket), do: {:ok, socket}

  # Read from the scope on each render, so the links follow a switch made
  # while the page is open.
  defp enabled_apps(scope), do: Enum.filter(Apps.registry(), &Apps.enabled?(scope, &1.id))
end
