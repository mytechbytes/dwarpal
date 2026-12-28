defmodule @@WEB_MODULE@@.AdminLive.Overview do
  @moduledoc """
  The first page of the admin area: how much there is, and what happened lately.
  Needs `platform_users:read`.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Admin, Audit}
  alias @@WEB_MODULE@@.AppShell

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_users:read"}})

  @impl true
  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Overview")}
        <:subtitle>{gettext("The platform at a glance.")}</:subtitle>
      </.header>

      <div class="grid gap-4 sm:grid-cols-2 xl:grid-cols-3">
        <.link
          :for={stat <- @stats}
          navigate={stat.href}
          id={"stat_#{stat.id}"}
          class="rounded-card border border-line bg-surface p-5 shadow-card hover:border-primary"
        >
          <p class="text-sm font-medium text-ink-muted">{stat.label}</p>
          <p class="mt-2 text-3xl font-bold tracking-tight">{stat.value}</p>
        </.link>
      </div>

      <.card :if={@events != []} id="recent_events">
        <:title>{gettext("Recent events")}</:title>
        <ul class="divide-y divide-line text-sm">
          <li :for={event <- @events} class="flex flex-wrap justify-between gap-2 py-2">
            <span class="font-mono text-xs">{event.action}</span>
            <span class="text-ink-muted">
              <.local_time
                id={"event_time_#{event.id}"}
                at={event.inserted_at}
                zone={@zone}
                locale={@current_scope.user.locale}
              />
            </span>
          </li>
        </ul>
      </.card>
    </AppShell.admin>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    socket = assign(socket, zone: Dwarpal.TimeZones.for_scope(scope))

    events =
      if Dwarpal.platform_can?(scope, "platform_audit:read"),
        do: Audit.list_platform(scope, limit: 8),
        else: []

    {:ok,
     assign(socket,
       page_title: gettext("Overview"),
       stats: stats(Admin.stats(scope)),
       events: events
     )}
  end

  defp stats(counts) do
    workspaces? = Dwarpal.Tenancy.workspace_screens?(Dwarpal.Tenancy.configured())
    users = Admin.path("/users")
    workspaces = Admin.path("/workspaces")

    for {id, label, value, href} <- [
          {"users", gettext("Users"), counts.users, users},
          {"new_users", gettext("New this week"), counts.new_users, users},
          {"suspended_users", gettext("Suspended users"), counts.suspended_users,
           users <> "?status[]=suspended"},
          {"workspaces", gettext("Workspaces"), counts.workspaces, workspaces},
          {"new_workspaces", gettext("New workspaces this week"), counts.new_workspaces,
           workspaces},
          {"suspended_workspaces", gettext("Suspended workspaces"), counts.suspended_workspaces,
           workspaces <> "?status[]=suspended"}
        ],
        value != nil and (workspaces? or href =~ users) do
      %{id: id, label: label, value: value, href: href}
    end
  end
end
