defmodule @@WEB_MODULE@@.AppShell do
  @moduledoc """
  The frames of the signed-in pages: `shell/1`, which `Layouts.app/1` and
  `admin/1` share, so a fix is made once; the admin area's own frame and menu;
  and `public/1` for pages seen signed out.
  """
  use @@WEB_MODULE@@, :html

  attr(:flash, :map, required: true)
  attr(:current_scope, :map, required: true)
  attr(:items, :list, required: true, doc: "The side menu (see `UiComponents.sidebar/1`).")
  attr(:nav_label, :string, required: true)
  attr(:id, :string, default: nil)
  attr(:header_class, :string, default: "border-b border-line")
  slot(:brand, required: true)
  slot(:header, required: true, doc: "What follows the menu button in the top bar.")
  slot(:footer, doc: "Under the menu, above the person's name.")
  slot(:inner_block, required: true)

  def shell(assigns) do
    ~H"""
    <Dwarpal.Web.Brand.style />
    <a
      href="#main"
      class="sr-only focus:not-sr-only focus:absolute focus:left-2 focus:top-2 focus:z-50 rounded-field bg-primary px-4 py-2 text-sm font-semibold text-on-primary"
    >
      {gettext("Skip to content")}
    </a>
    <Dwarpal.Components.impersonation_banner current_scope={@current_scope} />

    <div id={@id} class="min-h-screen lg:flex">
      <.sidebar items={@items} label={@nav_label}>
        <:brand>{render_slot(@brand)}</:brand>
        <:footer>
          {render_slot(@footer)}
          <%!-- A phone's header has no room for it. --%>
          <div class="flex justify-center py-1 sm:hidden">
            <Layouts.theme_toggle />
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
        <header class={[
          "flex h-16 items-center gap-2 bg-surface px-3 sm:gap-3 sm:px-8",
          @header_class
        ]}>
          <button
            type="button"
            class="inline-flex size-9 cursor-pointer items-center justify-center rounded-field text-ink-muted hover:bg-surface-muted lg:hidden"
            phx-click={show_nav()}
            aria-label={gettext("Open menu")}
          >
            <.icon name="hero-bars-3" class="size-5" />
          </button>
          {render_slot(@header)}
          <div class="hidden sm:block">
            <Layouts.theme_toggle />
          </div>
        </header>

        <main id="main" tabindex="-1" class="flex-1 px-4 py-6 sm:px-8 lg:py-8">
          <div class="mx-auto max-w-8xl space-y-5">
            {render_slot(@inner_block)}
          </div>
        </main>

        <.social_footer workspace={@current_scope && @current_scope.workspace} />
      </div>
    </div>

    <Layouts.flash_group flash={@flash} />
    """
  end

  @doc """
  The admin area, for the people who run the platform: its own menu, and a way
  back to the app. `config :dwarpal, admin: [layout: :app]` keeps these screens
  in the app's frame instead.
  """
  attr(:flash, :map, required: true)
  attr(:current_scope, :map, required: true)
  slot(:inner_block, required: true)

  def admin(assigns) do
    assigns = assign(assigns, :own_frame?, Dwarpal.Config.get([:admin, :layout]) == :admin)

    ~H"""
    <Layouts.app :if={!@own_frame?} flash={@flash} current_scope={@current_scope}>
      {render_slot(@inner_block)}
    </Layouts.app>
    <.shell
      :if={@own_frame?}
      id="admin_layout"
      flash={@flash}
      current_scope={@current_scope}
      items={admin_nav_items(@current_scope)}
      nav_label={gettext("Admin")}
      header_class="border-b-2 border-accent"
    >
      <:brand>{gettext("Platform admin")}</:brand>
      <:header>
        <span class="hidden min-w-0 items-center gap-2 text-sm font-semibold text-ink sm:inline-flex">
          <.icon name="hero-shield-check" class="size-5 text-accent" />
          <span class="truncate">{gettext("Admin area")}</span>
        </span>
        <span class="flex-1"></span>
        <.link href="/" id="back_to_app" class={button_class("outline", "sm")}>
          <.icon name="hero-arrow-uturn-left" class="size-4" />
          {gettext("Back to app")}
        </.link>
        <.link
          href={~p"/users/log-out"}
          method="delete"
          class="inline-flex h-9 shrink-0 items-center whitespace-nowrap rounded-field px-2 text-sm font-medium text-ink-muted hover:bg-surface-muted sm:px-3"
        >
          {gettext("Log out")}
        </.link>
      </:header>
      {render_slot(@inner_block)}
    </.shell>
    """
  end

  defp admin_nav_items(scope) do
    can = &Dwarpal.platform_can?(scope, &1)
    workspaces? = Dwarpal.Tenancy.workspace_screens?(Dwarpal.Tenancy.configured())
    settings? = can.("platform_settings:manage")

    groups = [
      {nil,
       [item(can.("platform_users:read"), gettext("Overview"), "hero-chart-bar-square", "")]},
      {gettext("People"),
       [
         item(can.("platform_users:read"), gettext("Users"), "hero-users", "/users"),
         item(
           workspaces? and can.("platform_workspaces:read"),
           gettext("Workspaces"),
           "hero-squares-2x2",
           "/workspaces"
         ),
         item(
           can.("platform_roles:manage"),
           gettext("Roles and permissions"),
           "hero-key",
           "/roles"
         )
       ]},
      {gettext("Settings"),
       [
         item(settings?, gettext("General"), "hero-cog-6-tooth", "/general"),
         item(
           Dwarpal.Features.flags() != [] and can.("platform_features:manage"),
           gettext("Features"),
           "hero-puzzle-piece",
           "/features"
         ),
         item(settings?, gettext("Social"), "hero-share", "/social"),
         item(settings?, gettext("Security"), "hero-lock-closed", "/security"),
         item(settings?, gettext("Email"), "hero-envelope", "/email")
       ]},
      {gettext("Records"),
       [
         item(
           can.("platform_audit:read"),
           gettext("Audit log"),
           "hero-clipboard-document-list",
           "/audit"
         )
       ]}
    ]

    groups =
      for {heading, items} <- groups, shown = Enum.reject(items, &is_nil/1), shown != [] do
        {heading, shown}
      end

    # Headings help once the menu is long.
    headed? = groups |> Enum.flat_map(&elem(&1, 1)) |> length() > 8

    items =
      Enum.flat_map(groups, fn {heading, items} ->
        if headed? and heading, do: [%{heading: heading} | items], else: items
      end)

    items ++ extra_items(:admin, scope)
  end

  defp item(false, _label, _icon, _page), do: nil

  defp item(true, label, icon, page),
    do: %{label: label, icon: icon, href: Dwarpal.Admin.path(page)}

  @doc """
  The app's own entries for a menu, from `config :dwarpal, menu: [admin:
  {@@WEB_MODULE@@.Nav, :admin, []}]` (or `workspace:`). The function is called with the
  scope and returns a list of `%{label:, icon:, href:}`.
  """
  def extra_items(menu, scope) do
    case Dwarpal.Config.get([:menu, menu]) do
      {module, function, args} -> apply(module, function, [scope | args])
      nil -> []
    end
  end

  @doc "Lists the pages of each group, with `config :dwarpal, menu: [style: :flat]`."
  def menu_style(items) do
    if Dwarpal.Config.get([:menu, :style]) == :flat do
      Enum.flat_map(items, fn
        %{children: children, icon: icon} -> Enum.map(children, &Map.put(&1, :icon, icon))
        item -> [item]
      end)
    else
      items
    end
  end

  @doc "What the platform wants people to read (`Dwarpal.Announcements`)."
  attr(:workspace, :map, default: nil)

  def announcements(assigns) do
    assigns = assign(assigns, :messages, Dwarpal.Announcements.current(assigns.workspace))

    ~H"""
    <div
      :for={{message, index} <- Enum.with_index(@messages)}
      id={"announcement_#{index}"}
      role="status"
      class="flex items-start gap-3 rounded-card border border-warning bg-warning-soft px-4 py-3 text-sm font-medium"
    >
      <.icon name="hero-megaphone" class="mt-0.5 size-4 shrink-0" />
      <span>{message}</span>
    </div>
    """
  end

  @doc "The name shown in the menu and on public pages."
  def app_name, do: Dwarpal.Site.get().name || "@@APP_MODULE@@"

  @doc "The social media links, when any are set (`Dwarpal.SocialLinks`)."
  attr(:workspace, :any, default: nil)

  def social_footer(assigns) do
    assigns = assign(assigns, :links, Dwarpal.SocialLinks.get(assigns.workspace))

    ~H"""
    <footer
      :if={@links != []}
      id="social_footer"
      class="flex flex-wrap justify-center gap-4 px-4 py-6 text-sm text-ink-muted"
    >
      <.social_link :for={link <- @links} link={link} />
    </footer>
    """
  end

  defp social_link(assigns) do
    ~H"""
    <a
      id={"social_#{@link.network}"}
      href={@link.url}
      target="_blank"
      rel="noopener noreferrer"
      class="hover:underline"
    >
      {@link.label}
    </a>
    """
  end

  @doc "The support, legal and social links, when any are set."
  def site_links(assigns) do
    assigns =
      assign(assigns, site: Dwarpal.Site.get(), links: Dwarpal.SocialLinks.get())

    ~H"""
    <footer
      :if={@site.support_email || @site.terms_url || @site.privacy_url || @links != []}
      id="site_footer"
      class="flex flex-wrap justify-center gap-4 px-4 py-6 text-sm text-ink-muted"
    >
      <a :if={@site.support_email} href={"mailto:" <> @site.support_email} class="hover:underline">
        {gettext("Contact support")}
      </a>
      <a :if={@site.terms_url} href={@site.terms_url} class="hover:underline">{gettext("Terms")}</a>
      <a :if={@site.privacy_url} href={@site.privacy_url} class="hover:underline">
        {gettext("Privacy")}
      </a>
      <.social_link :for={link <- @links} link={link} />
    </footer>
    """
  end

  @doc "The frame of a page seen signed out: the site's header and footer."
  attr(:flash, :map, required: true)
  slot(:inner_block, required: true)

  def public(assigns) do
    ~H"""
    <Dwarpal.Web.Brand.style />
    <a
      href="#main"
      class="sr-only focus:not-sr-only focus:absolute focus:left-2 focus:top-2 focus:z-50 rounded-field bg-primary px-4 py-2 text-sm font-semibold text-on-primary"
    >
      {gettext("Skip to content")}
    </a>
    <header class="flex h-16 items-center gap-2 border-b border-line bg-surface px-3 sm:gap-3 sm:px-8">
      <a href="/" class="inline-flex">
        <.brand_logo name={app_name()} />
      </a>
      <span class="flex-1"></span>
      <.button href={~p"/users/register"} variant="ghost" size="sm">{gettext("Register")}</.button>
      <.button href={~p"/users/log-in"} variant="primary" size="sm">{gettext("Log in")}</.button>
      <Layouts.theme_toggle />
    </header>

    <main id="main" tabindex="-1" class="px-4 py-12 sm:px-8 lg:py-16">
      <div class="mx-auto max-w-2xl space-y-5">
        {render_slot(@inner_block)}
      </div>
    </main>

    <.site_links />

    <Layouts.flash_group flash={@flash} />
    """
  end

  @doc "An on/off control."
  attr(:id, :string, required: true)
  attr(:checked, :boolean, required: true)
  attr(:label, :string, required: true)
  attr(:disabled, :boolean, default: false)
  attr(:rest, :global)

  def switch(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      role="switch"
      aria-checked={to_string(@checked)}
      aria-label={@label}
      disabled={@disabled}
      class={[
        "relative inline-flex h-6 w-11 shrink-0 cursor-pointer items-center rounded-full border px-0.5 transition-colors",
        "disabled:cursor-not-allowed disabled:opacity-50",
        if(@checked, do: "border-primary bg-primary", else: "border-line bg-surface-muted")
      ]}
      {@rest}
    >
      <span class={[
        "inline-block size-4.5 rounded-full shadow-card transition-transform motion-reduce:transition-none",
        if(@checked, do: "translate-x-5 bg-on-primary", else: "translate-x-0 bg-ink-muted")
      ]} />
    </button>
    """
  end
end
