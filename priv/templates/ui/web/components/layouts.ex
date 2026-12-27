defmodule @@WEB_MODULE@@.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use @@WEB_MODULE@@, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates("layouts/*")

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr(:flash, :map, required: true, doc: "the map of flash messages")

  attr(:current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"
  )

  slot(:banner,
    doc: "Shown above the page in place of the plan banner, for messages of your own."
  )

  slot(:inner_block, required: true)

  def app(assigns) do
    assigns =
      assign(assigns, :signed_in?, !!(assigns.current_scope && assigns.current_scope.user))

    ~H"""
    <a
      href="#main"
      class="sr-only focus:not-sr-only focus:absolute focus:left-2 focus:top-2 focus:z-50 rounded-field bg-primary px-4 py-2 text-sm font-semibold text-on-primary"
    >
      {gettext("Skip to content")}
    </a>
    <Dwarpal.Components.impersonation_banner current_scope={@current_scope} />

    <%= if @signed_in? do %>
      <div class="min-h-screen lg:flex">
        <.sidebar items={nav_items(@current_scope)} label={gettext("Main")}>
          <:brand>@@APP_MODULE@@</:brand>
          <:footer>
            <%!-- A phone's header has no room for it. --%>
            <div class="flex justify-center py-1 sm:hidden">
              <.theme_toggle />
            </div>
            <div class="flex items-center gap-2.5 py-1 lg:sidebar-collapsed:justify-center">
              <.avatar name={@current_scope.user.name} email={@current_scope.user.email} size="sm" />
              <span class="min-w-0 truncate text-[13px] lg:sidebar-collapsed:hidden">
                {@current_scope.user.email}
              </span>
            </div>
          </:footer>
        </.sidebar>

        <div class="flex min-w-0 flex-1 flex-col">
          <header class="flex h-16 items-center gap-2 border-b border-line bg-surface px-3 sm:gap-3 sm:px-8">
            <button
              type="button"
              class="inline-flex size-9 cursor-pointer items-center justify-center rounded-field text-ink-muted hover:bg-surface-muted lg:hidden"
              phx-click={show_nav()}
              aria-label={gettext("Open menu")}
            >
              <.icon name="hero-bars-3" class="size-5" />
            </button>
            <span
              :if={@current_scope.workspace}
              id="current_workspace"
              class="min-w-0 truncate text-sm font-semibold text-ink"
            >
              {@current_scope.workspace.name}
            </span>
            <span class="flex-1"></span>
            <.notification_bell
              :if={Dwarpal.Notifications.enabled?()}
              unread={@current_scope.unread_notifications}
            />
            <.link
              :if={workspaces?()}
              href="/workspaces"
              class="hidden h-9 items-center rounded-field px-3 text-sm font-medium text-ink-muted hover:bg-surface-muted sm:inline-flex"
            >
              {gettext("Workspaces")}
            </.link>
            <.link
              :if={Dwarpal.platform_can?(@current_scope, "platform_users:read")}
              navigate={~p"/admin/users"}
              id="admin_console_link"
              class="inline-flex h-9 shrink-0 items-center whitespace-nowrap rounded-field px-2 text-sm font-medium text-ink-muted hover:bg-surface-muted sm:px-3"
            >
              {gettext("Admin")}
            </.link>
            <.link
              href={~p"/users/settings"}
              class="inline-flex h-9 shrink-0 items-center whitespace-nowrap rounded-field px-2 text-sm font-medium text-ink-muted hover:bg-surface-muted sm:px-3"
            >
              {gettext("Settings")}
            </.link>
            <.link
              href={~p"/users/log-out"}
              method="delete"
              class="inline-flex h-9 shrink-0 items-center whitespace-nowrap rounded-field px-2 text-sm font-medium text-ink-muted hover:bg-surface-muted sm:px-3"
            >
              {gettext("Log out")}
            </.link>
            <div class="hidden sm:block">
              <.theme_toggle />
            </div>
          </header>

          <main id="main" tabindex="-1" class="flex-1 px-4 py-6 sm:px-8 lg:py-8">
            <div class="mx-auto max-w-8xl space-y-5">
              <%= if @banner == [] do %>
                <.plan_banner workspace={@current_scope.workspace} />
              <% else %>
                {render_slot(@banner)}
              <% end %>
              {render_slot(@inner_block)}
            </div>
          </main>
        </div>
      </div>
    <% else %>
      <header class="flex h-16 items-center gap-2 border-b border-line bg-surface px-3 sm:gap-3 sm:px-8">
        <a href="/" class="inline-flex">
          <.brand_logo name="@@APP_MODULE@@" />
        </a>
        <span class="flex-1"></span>
        <.button href={~p"/users/register"} variant="ghost" size="sm">{gettext("Register")}</.button>
        <.button href={~p"/users/log-in"} variant="primary" size="sm">{gettext("Log in")}</.button>
        <.theme_toggle />
      </header>

      <main id="main" tabindex="-1" class="px-4 py-12 sm:px-8 lg:py-16">
        <div class="mx-auto max-w-2xl space-y-5">
          {render_slot(@inner_block)}
        </div>
      </main>
    <% end %>

    <.flash_group flash={@flash} />
    """
  end

  # AP-09: the days left on a trial, or that the workspace is read-only.
  attr(:workspace, :map, default: nil)

  defp plan_banner(assigns) do
    ~H"""
    <Dwarpal.Components.plan_status_banner
      workspace={@workspace}
      class="rounded-card border border-line bg-surface px-4 py-3 text-sm data-[state=read_only]:border-warning data-[state=read_only]:bg-warning-soft data-[state=read_only]:font-semibold"
    >
      <:trial :let={plan}>
        {ngettext(
          "%{count} day left on your trial.",
          "%{count} days left on your trial.",
          plan.days_left
        )}
      </:trial>
      <:read_only>
        {gettext(
          "This workspace is read-only because its plan has ended. You can still read and export."
        )}
      </:read_only>
    </Dwarpal.Components.plan_status_banner>
    """
  end

  # The unread count is set on live pages, and updates there as things arrive.
  attr(:unread, :integer, default: nil)

  defp notification_bell(assigns) do
    ~H"""
    <.link
      navigate={~p"/users/notifications"}
      id="notification_bell"
      class="relative inline-flex size-9 shrink-0 items-center justify-center rounded-field text-ink-muted hover:bg-surface-muted"
      aria-label={
        if @unread && @unread > 0,
          do: gettext("Notifications, %{count} unread", count: @unread),
          else: gettext("Notifications")
      }
    >
      <.icon name="hero-bell" class="size-5" />
      <span
        :if={@unread && @unread > 0}
        id="notification_count"
        aria-hidden="true"
        class="absolute -right-0.5 -top-0.5 min-w-4 rounded-full bg-primary px-1 text-center text-[10px] font-bold leading-4 text-on-primary"
      >
        {if @unread > 99, do: "99+", else: @unread}
      </span>
    </.link>
    """
  end

  # The side navigation: a link, or a group of links. Two levels at most.
  # Items the person cannot open are left out, and a group with nothing left
  # is dropped. IDs are left off on purpose: screens keep their own.
  defp nav_items(scope) do
    cond do
      not workspace_mode?() ->
        [
          %{label: gettext("Home"), icon: "hero-home", href: "/"},
          %{label: gettext("Account"), icon: "hero-user-circle", href: ~p"/users/settings"}
        ]

      is_nil(scope.workspace) ->
        [
          if(workspaces?(),
            do: %{label: gettext("Workspaces"), icon: "hero-squares-2x2", href: "/workspaces"}
          ),
          %{label: gettext("Account"), icon: "hero-user-circle", href: ~p"/users/settings"}
        ]
        |> Enum.reject(&is_nil/1)

      true ->
        workspace_nav_items(scope, scope.workspace)
    end
  end

  defp workspace_nav_items(scope, workspace) do
    w = &Dwarpal.Workspaces.path(workspace, &1)
    can = &Dwarpal.can?(scope, &1)

    [
      %{label: gettext("Dashboard"), icon: "hero-home", href: w.("")},
      group(:members, gettext("Members"), "hero-users", [
        {gettext("All members"), w.("/members"), true},
        {gettext("Invitations"), w.("/invitations"), can.("members:manage")}
      ]),
      %{label: gettext("Roles"), icon: "hero-shield-check", href: w.("/roles")},
      # @@IF departments@@
      %{
        label: gettext("Departments"),
        icon: "hero-building-office-2",
        href: w.("/departments")
      },
      # @@END departments@@
      if(can.("audit:read"),
        do: %{
          label: gettext("Audit log"),
          icon: "hero-clipboard-document-list",
          href: w.("/audit")
        }
      ),
      group(:settings, gettext("Settings"), "hero-cog-6-tooth", [
        {gettext("General"), w.("/settings"), can.("settings:edit")},
        {gettext("Single sign-on"), w.("/sso"), Dwarpal.Sso.enabled?() and can.("settings:edit")},
        {gettext("Domains"), w.("/domains"), can.("settings:edit")},
        {gettext("Custom domains"), w.("/custom-domains"), can.("settings:edit")},
        {gettext("Apps"), w.("/apps"), can.("apps:manage")},
        {gettext("Webhooks"), w.("/webhooks"),
         Dwarpal.Webhooks.enabled?() and can.("webhooks:manage")},
        {gettext("API keys"), w.("/api-keys"),
         Dwarpal.ApiKeys.enabled?() and can.("api_keys:manage")}
      ])
    ]
    |> Enum.reject(&is_nil/1)
  end

  # Whether the app has the workspace screens (not `tenancy: :none` or
  # `:personal`) and a workspace picker (not a dedicated instance).
  defp workspaces?,
    do: workspace_mode?() and not Dwarpal.Workspaces.dedicated?()

  defp workspace_mode?, do: Dwarpal.Tenancy.workspace_screens?(Dwarpal.Tenancy.configured())

  defp group(key, label, icon, pages) do
    case for({text, href, true} <- pages, do: %{label: text, href: href}) do
      [] -> nil
      children -> %{key: key, label: label, icon: icon, children: children}
    end
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr(:flash, :map, required: true, doc: "the map of flash messages")
  attr(:id, :string, default: "flash-group", doc: "the optional id of flash container")

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="relative flex items-center rounded-full border border-line bg-surface-muted p-0.5">
      <div class="absolute left-0.5 h-[calc(100%-4px)] w-[calc(33.333%-1px)] rounded-full bg-surface shadow-card transition-[left] motion-reduce:transition-none [[data-theme=light]_&]:left-[calc(33.333%+0.5px)] [[data-theme=dark]_&]:left-[calc(66.666%-0.5px)] [[data-theme-source=system]_&]:!left-0.5" />

      <button
        type="button"
        class="relative flex w-1/3 cursor-pointer p-2 text-ink-muted hover:text-ink"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
        aria-label={gettext("Use the system theme")}
      >
        <.icon name="hero-computer-desktop-micro" class="size-4" />
      </button>

      <button
        type="button"
        class="relative flex w-1/3 cursor-pointer p-2 text-ink-muted hover:text-ink"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
        aria-label={gettext("Use the light theme")}
      >
        <.icon name="hero-sun-micro" class="size-4" />
      </button>

      <button
        type="button"
        class="relative flex w-1/3 cursor-pointer p-2 text-ink-muted hover:text-ink"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
        aria-label={gettext("Use the dark theme")}
      >
        <.icon name="hero-moon-micro" class="size-4" />
      </button>
    </div>
    """
  end
end
