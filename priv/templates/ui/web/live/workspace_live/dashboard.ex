defmodule @@WEB_MODULE@@.WorkspaceLive.Dashboard do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Apps, Workspaces}

  def render(assigns) do
    # Read from the scope on each render, so the page follows a switch made
    # while it is open.
    assigns = assign(assigns, :apps, enabled_apps(assigns.current_scope))

    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        <span id="workspace_name">{@current_scope.workspace.name}</span>
        <:subtitle>
          {gettext("You are %{roles} here.",
            roles: Enum.join(@current_scope.membership.roles, ", ")
          )}
        </:subtitle>
      </.header>

      <div id="workspace_stats" class="grid gap-4 sm:grid-cols-3">
        <.stat label={gettext("Members")} value={@member_count} />
        <.stat
          :if={@open_invitations}
          label={gettext("Open invitations")}
          value={@open_invitations}
        />
        <.stat label={gettext("Apps on")} value={length(@apps)} />
      </div>

      <.card>
        <:title>{gettext("Shortcuts")}</:title>
        <div class="flex flex-wrap gap-2">
          <.link
            navigate={Workspaces.path(@current_scope.workspace, "/members")}
            id="members_link"
            class={button_class("outline", "sm")}
          >
            {gettext("Members")}
          </.link>
          <%!-- Each app that is on gets a link to /w/:slug/<app id>. Point your
                routes there, or change the link to suit. --%>
          <.link
            :for={app <- @apps}
            navigate={Workspaces.path(@current_scope.workspace, "/#{app.id}")}
            id={"#{app.id}_link"}
            class={button_class("outline", "sm")}
          >
            {app.name}
          </.link>
          <.can scope={@current_scope} permission="apps:manage">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/apps")}
              id="apps_link"
              class={button_class("outline", "sm")}
            >
              {gettext("Apps")}
            </.link>
          </.can>
          <.can scope={@current_scope} permission="audit:read">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/audit")}
              id="workspace_audit_link"
              class={button_class("outline", "sm")}
            >
              {gettext("Audit log")}
            </.link>
          </.can>
          <.can :if={Dwarpal.Sso.enabled?()} scope={@current_scope} permission="settings:edit">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/sso")}
              id="workspace_sso_link"
              class={button_class("outline", "sm")}
            >
              {gettext("SSO")}
            </.link>
          </.can>
          <.can scope={@current_scope} permission="settings:edit">
            <.link
              navigate={Workspaces.path(@current_scope.workspace, "/settings")}
              id="workspace_settings_link"
              class={button_class("outline", "sm")}
            >
              {gettext("Settings")}
            </.link>
          </.can>
        </div>
      </.card>

      <p class="text-sm text-ink-muted">
        {gettext("This is where the workspace's apps go. Everything under")}
        <code>{Workspaces.path(@current_scope.workspace)}</code>
        {gettext("belongs to this workspace.")}
      </p>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    open_invitations =
      case Dwarpal.Invitations.list(scope) do
        {:ok, list} -> length(list)
        _ -> nil
      end

    {:ok,
     assign(socket,
       member_count: length(Dwarpal.Members.list(scope)),
       open_invitations: open_invitations
     )}
  end

  # Read from the scope on each render, so the links follow a switch made
  # while the page is open.
  defp enabled_apps(scope), do: Enum.filter(Apps.registry(), &Apps.enabled?(scope, &1.id))
end
