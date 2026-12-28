defmodule @@WEB_MODULE@@.UIComponents do
  @moduledoc """
  The rest of the component set the screens are built from (UI-03): badge,
  avatar, card, tabs, dialog and dropdown menu. `@@WEB_MODULE@@.CoreComponents`
  has the button, input (text, select, checkbox), table and toast (flash).

  Everything is plain Tailwind. Colours, radii, shadows and the font come from
  the tokens in `assets/css/theme.css`; edit that file to restyle the whole
  set, for light and dark themes alike (UI-05). Nothing here hard-codes a
  colour.

  Every interactive component is keyboard-operable and labelled, and the
  dialog keeps focus inside while it is open (UI-04).
  """
  use Phoenix.Component
  import Dwarpal.Web.Translate

  import @@WEB_MODULE@@.CoreComponents,
    only: [icon: 1, button: 1, button_class: 1, button_class: 2, control_class: 0]

  alias Phoenix.LiveView.JS

  @doc """
  A small label, such as a role or a status.

      <.badge>owner</.badge>
      <.badge variant="success">Enabled</.badge>
  """
  attr(:variant, :string,
    default: "neutral",
    values: ~w(neutral primary success warning error info)
  )

  attr(:class, :any, default: nil)
  attr(:rest, :global)
  slot(:inner_block, required: true)

  def badge(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex h-5.5 items-center whitespace-nowrap rounded-full px-2 text-xs font-semibold",
        badge_class(@variant),
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </span>
    """
  end

  # Each is a soft background with a darker text of the same hue; the pairs
  # in theme.css keep a 4.5:1 contrast ratio in both themes.
  defp badge_class("neutral"), do: "bg-surface-muted text-ink-muted"
  defp badge_class("primary"), do: "bg-primary-soft text-primary"
  defp badge_class("success"), do: "bg-success-soft text-success"
  defp badge_class("warning"), do: "bg-warning-soft text-warning"
  defp badge_class("error"), do: "bg-danger-soft text-danger"
  defp badge_class("info"), do: "bg-info-soft text-info"

  @doc """
  A round picture, or the initials of `name` when there is none. The picture
  has empty alt text because the name is always shown next to it.

      <.avatar name={@user.name} email={@user.email} src={@user.avatar_url} />
  """
  attr(:name, :string, default: nil)
  attr(:email, :string, default: nil)
  attr(:src, :string, default: nil)
  attr(:size, :string, default: "md", values: ~w(sm md lg xl))
  attr(:rest, :global)

  def avatar(assigns) do
    assigns = assign(assigns, :initials, initials(assigns.name, assigns.email))

    ~H"""
    <span class="inline-flex shrink-0" {@rest}>
      <img :if={@src} src={@src} alt="" class={["rounded-full object-cover", avatar_size(@size)]} />
      <span
        :if={!@src}
        class={[
          "inline-flex items-center justify-center rounded-full bg-primary-soft font-semibold text-primary",
          avatar_size(@size)
        ]}
        aria-hidden="true"
      >
        {@initials}
      </span>
    </span>
    """
  end

  defp avatar_size("sm"), do: "size-8 text-xs"
  defp avatar_size("md"), do: "size-10 text-sm"
  defp avatar_size("lg"), do: "size-16 text-xl"
  defp avatar_size("xl"), do: "size-24 text-3xl"

  @doc "Up to two capital letters for a name, else from the email."
  def initials(name, email) do
    source = if name in [nil, ""], do: email || "?", else: name

    source
    |> String.split(~r/[\s@._-]+/, trim: true)
    |> Enum.take(2)
    |> Enum.map_join(&String.first/1)
    |> String.upcase()
  end

  @doc """
  A titled box.

      <.card>
        <:title>Profile</:title>
        Body
        <:actions><.button>Save</.button></:actions>
      </.card>
  """
  attr(:id, :string, default: nil)
  attr(:class, :any, default: nil)
  attr(:rest, :global)
  slot(:title)
  slot(:inner_block, required: true)
  slot(:actions)

  def card(assigns) do
    ~H"""
    <section
      id={@id}
      class={["rounded-card border border-line bg-surface p-6 shadow-card", @class]}
      {@rest}
    >
      <div class="space-y-4">
        <h2 :if={@title != []} class="text-base font-semibold text-ink">{render_slot(@title)}</h2>
        {render_slot(@inner_block)}
        <div :if={@actions != []} class="flex justify-end gap-2">{render_slot(@actions)}</div>
      </div>
    </section>
    """
  end

  @doc """
  Navigation tabs: each is a link, and the current one is marked for screen
  readers.

      <.tabs label={t("Account")}>
        <:tab navigate={~p"/users/settings"} active>Profile</:tab>
        <:tab navigate={~p"/users/sessions"}>Devices</:tab>
      </.tabs>
  """
  attr(:label, :string, required: true, doc: "Names the group for screen readers.")

  slot :tab, required: true do
    attr(:navigate, :string, required: true)
    attr(:active, :boolean)
  end

  def tabs(assigns) do
    ~H"""
    <nav aria-label={@label} class="mb-4 flex gap-1 overflow-x-auto border-b border-line">
      <.link
        :for={tab <- @tab}
        navigate={tab.navigate}
        class={[
          "-mb-px whitespace-nowrap border-b-2 px-3 py-3 text-sm font-medium transition-colors",
          tab[:active] && "border-primary font-semibold text-primary",
          !tab[:active] && "border-transparent text-ink-muted hover:text-ink"
        ]}
        aria-current={tab[:active] && "page"}
      >
        {render_slot(tab)}
      </.link>
    </nav>
    """
  end

  @doc """
  The tab bar at the top of the account pages: overview, security, devices,
  API tokens and data. Each page of the account renders it with its own tab
  active, so the pages read as one profile.

      <.profile_tabs active={:security} />
  """
  attr(:active, :atom, required: true, values: [:overview, :security, :sessions, :tokens, :data])

  def profile_tabs(assigns) do
    ~H"""
    <.tabs label={t("Account")}>
      <:tab navigate="/users/settings" active={@active == :overview}>
        {t("Overview")}
      </:tab>
      <:tab navigate="/users/settings/security" active={@active == :security}>
        {t("Security")}
      </:tab>
      <:tab navigate="/users/sessions" active={@active == :sessions}>
        {t("Sessions & devices")}
      </:tab>
      <:tab
        :if={Dwarpal.ApiTokens.enabled?()}
        navigate="/users/settings/api-tokens"
        active={@active == :tokens}
      >
        {t("API tokens")}
      </:tab>
      <:tab navigate="/users/settings/data" active={@active == :data}>
        {t("Data & privacy")}
      </:tab>
    </.tabs>
    """
  end

  @doc """
  A section with a title and an Edit button that opens a drawer. The button
  sends `phx-click` with `edit`, so the LiveView decides which drawer to show.

      <.section_card title={t("About")} edit="profile">
        <.detail label={t("Name")}>Asha Rao</.detail>
      </.section_card>
  """
  attr(:id, :string, default: nil)
  attr(:title, :string, required: true)
  attr(:edit, :string, default: nil, doc: "The drawer the Edit button opens; none hides it.")
  attr(:class, :any, default: nil)
  slot(:inner_block, required: true)
  slot(:actions, doc: "Extra buttons beside Edit.")

  def section_card(assigns) do
    ~H"""
    <section
      id={@id}
      class={["group rounded-card border border-line bg-surface p-5 shadow-card", @class]}
    >
      <div class="mb-3 flex items-center justify-between gap-3">
        <h2 class="text-base font-semibold text-ink">{@title}</h2>
        <div class="flex items-center gap-1">
          {render_slot(@actions)}
          <button
            :if={@edit}
            type="button"
            id={"edit_#{@edit}"}
            phx-click="edit"
            phx-value-section={@edit}
            class="inline-flex cursor-pointer items-center gap-1 rounded-field px-2 py-1 text-sm font-medium text-primary hover:bg-primary-soft focus-visible:bg-primary-soft lg:opacity-0 lg:group-hover:opacity-100 lg:focus-visible:opacity-100"
            aria-label={t("Edit %{section}", section: @title)}
          >
            <.icon name="hero-pencil-square" class="size-4" />
            {t("Edit")}
          </button>
        </div>
      </div>
      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc "One label and value line inside a `section_card`."
  attr(:label, :string, required: true)
  attr(:class, :any, default: nil)
  slot(:inner_block, required: true)

  def detail(assigns) do
    ~H"""
    <div class={["flex gap-3 py-1.5 text-sm", @class]}>
      <dt class="w-28 shrink-0 text-ink-faint">{@label}</dt>
      <dd class="min-w-0 break-words text-ink">{render_slot(@inner_block)}</dd>
    </div>
    """
  end

  @doc """
  The settings screens of a workspace, with their pages as vertical tabs on the
  left. Each page wraps its content in it and names its own tab. A tab shows
  only to someone who may open that page.

      <.settings_shell scope={@current_scope} active={:sso}>
        ...
      </.settings_shell>
  """
  attr(:scope, :map, required: true)
  attr(:active, :atom, required: true)
  slot(:inner_block, required: true)

  def settings_shell(assigns) do
    assigns = assign(assigns, :groups, settings_groups(assigns.scope))

    ~H"""
    <div class="gap-8 lg:grid lg:grid-cols-[13rem_minmax(0,1fr)]">
      <nav aria-label={t("Settings")} class="mb-6 lg:mb-0">
        <div :for={{label, items} <- @groups} class="mb-4">
          <p class="mb-1 px-3 text-xs font-semibold uppercase tracking-wide text-ink-faint">
            {label}
          </p>
          <ul class="flex flex-wrap gap-1 lg:block lg:space-y-0.5">
            <li :for={item <- items}>
              <.link
                navigate={item.href}
                aria-current={item.key == @active && "page"}
                class={[
                  "block rounded-field border-l-[3px] px-3 py-2 text-sm transition-colors",
                  item.key == @active &&
                    "border-primary bg-primary-soft font-semibold text-primary",
                  item.key != @active &&
                    "border-transparent text-ink-muted hover:bg-surface-muted hover:text-ink",
                  item[:danger] && item.key != @active && "text-danger"
                ]}
              >
                {item.label}
              </.link>
            </li>
          </ul>
        </div>
      </nav>
      <div class="min-w-0">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  defp settings_groups(scope) do
    w = &Dwarpal.Workspaces.path(scope.workspace, &1)
    can = &Dwarpal.can?(scope, &1)

    [
      {t("Workspace"),
       [
         if(can.("settings:edit"),
           do: %{key: :general, label: t("General"), href: w.("/settings")}
         ),
         if(can.("settings:edit"),
           do: %{key: :overrides, label: t("Overrides"), href: w.("/settings/overrides")}
         )
       ]},
      {t("Access"),
       [
         if(Dwarpal.Sso.enabled?() and can.("settings:edit"),
           do: %{key: :sso, label: t("Single sign-on"), href: w.("/sso")}
         ),
         if(can.("settings:edit"),
           do: %{key: :domains, label: t("Domains"), href: w.("/domains")}
         ),
         if(can.("settings:edit"),
           do: %{
             key: :custom_domains,
             label: t("Custom domains"),
             href: w.("/custom-domains")
           }
         )
       ]},
      {t("Integrations"),
       [
         if(can.("apps:manage"), do: %{key: :apps, label: t("Apps"), href: w.("/apps")})
       ]},
      {t("Data"),
       [
         if(can.("settings:edit"),
           do: %{key: :data, label: t("Export"), href: w.("/settings/data")}
         ),
         if(can.("workspace:delete"),
           do: %{
             key: :danger,
             label: t("Delete workspace"),
             href: w.("/settings/danger"),
             danger: true
           }
         )
       ]}
    ]
    |> Enum.map(fn {label, items} -> {label, Enum.reject(items, &is_nil/1)} end)
    |> Enum.reject(fn {_label, items} -> items == [] end)
  end

  @doc """
  A modal dialog. Focus stays inside while it is open, Escape and the close
  button close it, and focus returns to what opened it.

      <.button phx-click={show_dialog("confirm-remove")}>Remove</.button>

      <.dialog id="confirm-remove">
        <:title>Remove member?</:title>
        They lose access at once.
        <:actions>
          <.button phx-click={hide_dialog("confirm-remove")}>Cancel</.button>
          <.button variant="danger" phx-click="remove">Remove</.button>
        </:actions>
      </.dialog>
  """
  attr(:id, :string, required: true)
  attr(:show, :boolean, default: false)
  attr(:on_cancel, JS, default: %JS{})
  slot(:title, required: true)
  slot(:inner_block, required: true)
  slot(:actions)

  def dialog(assigns) do
    ~H"""
    <div
      id={@id}
      class="fixed inset-0 z-50 hidden items-center justify-center p-4"
      role="dialog"
      aria-modal="true"
      aria-labelledby={"#{@id}-title"}
      phx-mounted={@show && show_dialog(@id)}
      phx-remove={hide_dialog(@id)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
    >
      <.focus_wrap
        id={"#{@id}-focus"}
        class="relative z-10 max-h-full w-full max-w-lg overflow-y-auto rounded-dialog bg-surface p-6 shadow-pop"
        phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
        phx-key="escape"
      >
        <button
          type="button"
          class="absolute right-3 top-3 inline-flex size-8 cursor-pointer items-center justify-center rounded-full text-ink-muted hover:bg-surface-muted hover:text-ink"
          phx-click={JS.exec("data-cancel", to: "##{@id}")}
          aria-label={t("Close")}
        >
          ✕
        </button>
        <h3 id={"#{@id}-title"} class="pr-8 text-lg font-semibold text-ink">{render_slot(@title)}</h3>
        <div class="py-4 text-sm text-ink-muted">{render_slot(@inner_block)}</div>
        <div :if={@actions != []} class="flex justify-end gap-2">{render_slot(@actions)}</div>
      </.focus_wrap>
      <div
        class="absolute inset-0 bg-ink/50"
        phx-click={JS.exec("data-cancel", to: "##{@id}")}
        aria-hidden="true"
      >
      </div>
    </div>
    """
  end

  @doc "Opens the dialog `id` and moves focus into it."
  def show_dialog(js \\ %JS{}, id) do
    js
    |> JS.remove_class("hidden", to: "##{id}")
    |> JS.add_class("flex", to: "##{id}")
    |> JS.focus_first(to: "##{id}-focus")
  end

  @doc "Closes the dialog `id` and returns focus to what opened it."
  def hide_dialog(js \\ %JS{}, id) do
    js
    |> JS.add_class("hidden", to: "##{id}")
    |> JS.remove_class("flex", to: "##{id}")
    |> JS.pop_focus()
  end

  @doc """
  A button that opens a list of actions. Escape or a click outside closes it.

      <.dropdown id="row-1" label={t("Actions")}>
        <:item navigate={~p"/users/sessions"}>Open</:item>
        <:item phx-click="remove" phx-value-id="1">Remove</:item>
      </.dropdown>
  """
  attr(:id, :string, required: true)
  attr(:label, :string, required: true, doc: "The accessible name of the button.")
  slot(:trigger, doc: "What the button shows. Defaults to three dots.")

  slot :item, required: true do
    attr(:navigate, :string)
    attr(:"phx-click", :string)
    attr(:"phx-value-id", :string)
    attr(:"phx-value-user-id", :string)
    attr(:"data-confirm", :string)
    attr(:danger, :boolean)
  end

  def dropdown(assigns) do
    ~H"""
    <div class="inline-block">
      <%!-- A popover sits in the browser's top layer, so a table's scroll box cannot clip it. --%>
      <button
        type="button"
        id={"#{@id}-button"}
        class={[
          "inline-flex h-8 cursor-pointer items-center justify-center rounded-field px-3 text-[13px] font-semibold",
          "text-ink-muted hover:bg-surface-muted hover:text-ink"
        ]}
        aria-haspopup="menu"
        aria-label={@label}
        popovertarget={"#{@id}-menu"}
      >
        <%= if @trigger == [] do %>
          <span aria-hidden="true">⋯</span>
        <% else %>
          {render_slot(@trigger)}
        <% end %>
      </button>
      <div
        id={"#{@id}-menu"}
        popover
        role="menu"
        aria-labelledby={"#{@id}-button"}
        class="fixed inset-x-4 top-auto bottom-4 m-0 w-auto rounded-card border border-line bg-surface p-1 text-ink shadow-pop sm:inset-x-auto sm:right-4 sm:w-64"
      >
        <%= for item <- @item do %>
          <.link
            :if={item[:navigate]}
            role="menuitem"
            navigate={item.navigate}
            class={menu_item_class()}
          >
            {render_slot(item)}
          </.link>
          <button
            :if={!item[:navigate]}
            type="button"
            role="menuitem"
            class={[
              menu_item_class(),
              "w-full cursor-pointer text-left",
              item[:danger] && "!text-danger"
            ]}
            popovertarget={"#{@id}-menu"}
            popovertargetaction="hide"
            phx-click={item[:"phx-click"]}
            phx-value-id={item[:"phx-value-id"]}
            phx-value-user-id={item[:"phx-value-user-id"]}
            data-confirm={item[:"data-confirm"]}
          >
            {render_slot(item)}
          </button>
        <% end %>
      </div>
    </div>
    """
  end

  @doc """
  The actions of a table row: buttons on a wide screen, one "⋯" menu on a
  phone, where a row of buttons would run off the edge.

      <.row_actions id={"token_actions_\#{t.id}"} label="Actions for laptop">
        <:action phx-click="revoke" phx-value-id={t.id} danger data-confirm="Revoke?">
          Revoke
        </:action>
      </.row_actions>

  Each `:action` is a button (`phx-click`), or a link (`navigate`). `variant`
  picks the wide-screen button style ("outline" by default); `danger` makes it
  the red one and marks the menu item.
  """
  attr(:id, :string, required: true)
  attr(:label, :string, required: true, doc: "The phone menu's accessible name.")

  slot :action, required: true do
    attr(:navigate, :string)
    attr(:"phx-click", :string)
    attr(:"phx-value-id", :string)
    attr(:"data-confirm", :string)
    attr(:variant, :string)
    attr(:danger, :boolean)
  end

  def row_actions(assigns) do
    ~H"""
    <div>
      <div id={@id} class="flex justify-end gap-2 max-sm:hidden">
        <%= for action <- @action do %>
          <.link
            :if={action[:navigate]}
            navigate={action.navigate}
            class={button_class(action[:variant] || "outline", "sm")}
          >
            {render_slot(action)}
          </.link>
          <button
            :if={!action[:navigate]}
            type="button"
            class={
              button_class(
                if(action[:danger], do: "danger-soft", else: action[:variant] || "outline"),
                "sm"
              )
            }
            phx-click={action[:"phx-click"]}
            phx-value-id={action[:"phx-value-id"]}
            data-confirm={action[:"data-confirm"]}
          >
            {render_slot(action)}
          </button>
        <% end %>
      </div>
      <div class="flex justify-end sm:hidden">
        <.dropdown id={"#{@id}_menu"} label={@label}>
          <:item
            :for={action <- @action}
            navigate={action[:navigate]}
            phx-click={action[:"phx-click"]}
            phx-value-id={action[:"phx-value-id"]}
            data-confirm={action[:"data-confirm"]}
            danger={action[:danger]}
          >
            {render_slot(action)}
          </:item>
        </.dropdown>
      </div>
    </div>
    """
  end

  defp menu_item_class,
    do: "block rounded-field px-3 py-3 text-sm text-ink hover:bg-surface-muted"

  ## Feedback and layout pieces

  @doc """
  The application's small logo, on a white tile so it reads on the dark sidebar
  and brand panel. The picture is `priv/static/images/logo-mark.webp`: replace
  that file with your own.

      <.brand_mark />
  """
  attr(:size, :string, default: "md", values: ~w(sm md))
  attr(:class, :any, default: nil)

  def brand_mark(assigns) do
    ~H"""
    <span class={[
      "inline-flex shrink-0 items-center justify-center rounded-field bg-white shadow-card",
      @size == "sm" && "size-8 p-1",
      @size == "md" && "size-10 p-1.5",
      @class
    ]}>
      <img src="/images/logo-mark.webp" class="size-full object-contain" alt="" />
    </span>
    """
  end

  @doc """
  The application's full logo (mark and name) for light backgrounds. The picture
  is `priv/static/images/logo.webp`: replace that file with your own. On a dark
  theme it sits on a white tile.

      <.brand_logo name="My App" />
  """
  attr(:name, :string, required: true, doc: "The accessible name of the logo.")
  attr(:class, :any, default: "h-9")

  def brand_logo(assigns) do
    ~H"""
    <span class="inline-flex items-center rounded-field dark:bg-white dark:px-2 dark:py-1">
      <img src="/images/logo.webp" class={["w-auto", @class]} alt={@name} />
    </span>
    """
  end

  @doc """
  A message box in the page, for notices that stay until the page changes.

      <.alert kind="warning">Two-factor is off for 3 admins.</.alert>
  """
  attr(:kind, :string, default: "info", values: ~w(info success warning error))
  attr(:class, :any, default: nil)
  attr(:rest, :global)
  slot(:inner_block, required: true)

  def alert(assigns) do
    ~H"""
    <div
      role={@kind in ["error", "warning"] && "alert"}
      class={["flex items-start gap-3 rounded-card border p-4 text-sm", alert_class(@kind), @class]}
      {@rest}
    >
      <span class={["mt-0.5 size-5 shrink-0", alert_icon(@kind)]} aria-hidden="true"></span>
      <div class="min-w-0 flex-1">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  defp alert_class("info"), do: "border-info/30 bg-info-soft text-info"
  defp alert_class("success"), do: "border-success/30 bg-success-soft text-success"
  defp alert_class("warning"), do: "border-warning/30 bg-warning-soft text-warning"
  defp alert_class("error"), do: "border-danger/30 bg-danger-soft text-danger"

  defp alert_icon("info"), do: "hero-information-circle"
  defp alert_icon("success"), do: "hero-check-circle"
  defp alert_icon("warning"), do: "hero-exclamation-triangle"
  defp alert_icon("error"), do: "hero-exclamation-circle"

  @doc """
  A figure with a label, for dashboards.

      <.stat label="Members" value="128" note="+6 this week" />
  """
  attr(:label, :string, required: true)
  attr(:value, :any, required: true)
  attr(:note, :string, default: nil)
  attr(:tone, :string, default: "neutral", values: ~w(neutral success danger))

  def stat(assigns) do
    ~H"""
    <div class="rounded-card border border-line bg-surface p-5 shadow-card">
      <div class="text-sm font-medium text-ink-muted">{@label}</div>
      <div class="mt-2 text-3xl font-semibold tracking-tight text-ink tabular-nums">{@value}</div>
      <div
        :if={@note}
        class={[
          "mt-1 text-xs",
          @tone == "neutral" && "text-ink-faint",
          @tone == "success" && "text-success",
          @tone == "danger" && "text-danger"
        ]}
      >
        {@note}
      </div>
    </div>
    """
  end

  @doc """
  What a list shows when it has nothing in it, with the next step.

      <.empty_state title="No members yet">
        Invite your team.
        <:actions><.button navigate={~p"/invite"}>Invite</.button></:actions>
      </.empty_state>
  """
  attr(:title, :string, required: true)
  attr(:icon, :string, default: "hero-inbox")
  slot(:inner_block)
  slot(:actions)

  def empty_state(assigns) do
    ~H"""
    <div class="rounded-card border border-dashed border-line-strong bg-surface px-6 py-12 text-center">
      <.icon name={@icon} class="mx-auto size-8 text-ink-faint" />
      <h3 class="mt-3 text-base font-semibold text-ink">{@title}</h3>
      <p :if={@inner_block != []} class="mx-auto mt-1 max-w-sm text-sm text-ink-muted">
        {render_slot(@inner_block)}
      </p>
      <div :if={@actions != []} class="mt-4 flex justify-center gap-2">{render_slot(@actions)}</div>
    </div>
    """
  end

  @doc "A thin rule, with an optional word in the middle."
  attr(:class, :any, default: nil)
  slot(:inner_block)

  def divider(assigns) do
    ~H"""
    <div class={["flex items-center gap-3 text-sm text-ink-faint", @class]} role="separator">
      <span class="h-px flex-1 bg-line"></span>
      <span :if={@inner_block != []}>{render_slot(@inner_block)}</span>
      <span :if={@inner_block != []} class="h-px flex-1 bg-line"></span>
    </div>
    """
  end

  @doc """
  A panel that slides in from the right: for a filter form or a short edit
  form. It works like `dialog/1`: focus stays inside, Escape and the close
  button close it, and `show_drawer/1` and `hide_drawer/1` open and close it
  without a trip to the server.

      <.button phx-click={show_drawer("filters")}>Filters</.button>

      <.drawer id="filters">
        <:title>Filters</:title>
        ...
        <:footer><.button phx-click={hide_drawer("filters")}>Cancel</.button></:footer>
      </.drawer>
  """
  attr(:id, :string, required: true)
  attr(:show, :boolean, default: false)
  attr(:on_cancel, JS, default: %JS{})
  slot(:title, required: true)
  slot(:inner_block, required: true)
  slot(:footer)

  def drawer(assigns) do
    ~H"""
    <div
      id={@id}
      class="fixed inset-0 z-40 hidden"
      role="dialog"
      aria-modal="true"
      aria-labelledby={"#{@id}-title"}
      phx-mounted={@show && show_drawer(@id)}
      phx-remove={hide_drawer(@id)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
    >
      <div
        class="absolute inset-0 bg-ink/45"
        phx-click={JS.exec("data-cancel", to: "##{@id}")}
        aria-hidden="true"
      >
      </div>
      <.focus_wrap
        id={"#{@id}-focus"}
        class="absolute inset-y-0 right-0 flex w-full max-w-md flex-col bg-surface shadow-pop"
        phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
        phx-key="escape"
      >
        <header class="flex items-center justify-between border-b border-line px-6 py-5">
          <h2 id={"#{@id}-title"} class="text-lg font-semibold text-ink">{render_slot(@title)}</h2>
          <button
            type="button"
            class="inline-flex size-8 cursor-pointer items-center justify-center rounded-full text-ink-muted hover:bg-surface-muted hover:text-ink"
            phx-click={JS.exec("data-cancel", to: "##{@id}")}
            aria-label={t("Close")}
          >
            <.icon name="hero-x-mark" class="size-5" />
          </button>
        </header>
        <div class="flex-1 overflow-y-auto px-6 py-5">{render_slot(@inner_block)}</div>
        <footer
          :if={@footer != []}
          class="flex items-center justify-between gap-3 border-t border-line px-6 py-4"
        >
          {render_slot(@footer)}
        </footer>
      </.focus_wrap>
    </div>
    """
  end

  @doc "Opens the drawer `id` and moves focus into it."
  def show_drawer(js \\ %JS{}, id) do
    js
    |> JS.show(to: "##{id}", display: "block")
    |> JS.focus_first(to: "##{id}-focus")
  end

  @doc "Closes the drawer `id` and returns focus to what opened it."
  def hide_drawer(js \\ %JS{}, id) do
    js
    |> JS.hide(to: "##{id}")
    |> JS.pop_focus()
  end

  ## Times

  @doc """
  A moment shown in the viewer's time zone (`Dwarpal.TimeZones.for_scope/1`). The browser does the
  conversion, so the page reads in UTC until the hook has run.

      <.local_time
        id={"created_\#{@order.id}"}
        at={@order.inserted_at}
        zone={Dwarpal.TimeZones.for_scope(@current_scope)}
        locale={@current_scope.user.locale}
      />
  """
  attr(:id, :string, required: true)
  attr(:at, DateTime, required: true)
  attr(:zone, :string, required: true, doc: "A zone name such as `Asia/Kolkata`.")
  attr(:locale, :string, required: true)
  attr(:precision, :atom, default: :minute, values: [:minute, :second])

  def local_time(assigns) do
    ~H"""
    <time
      id={@id}
      phx-hook=".LocalTime"
      datetime={DateTime.to_iso8601(@at)}
      data-zone={@zone}
      data-locale={@locale}
      data-precision={@precision}
    >{utc_text(@at, @precision)}</time>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".LocalTime">
      export default {
        mounted() { this.show() },
        updated() { this.show() },
        show() {
          const {zone, locale, precision} = this.el.dataset
          const options = {
            day: "2-digit", month: "short", year: "numeric",
            hour: "2-digit", minute: "2-digit", hourCycle: "h23",
            timeZone: zone, timeZoneName: "short"
          }
          if (precision === "second") options.second = "2-digit"

          try {
            const at = new Date(this.el.getAttribute("datetime"))
            this.el.textContent = new Intl.DateTimeFormat(locale, options).format(at)
          } catch (_error) {
            // A zone or locale the browser does not know: the UTC text stays.
          }
        }
      }
    </script>
    """
  end

  defp utc_text(at, :second), do: Calendar.strftime(at, "%d %b %Y, %H:%M:%S UTC")
  defp utc_text(at, :minute), do: Calendar.strftime(at, "%d %b %Y, %H:%M UTC")

  ## Lists: filters and pages

  @doc """
  One applied filter, shown on the list page. Each value has its own remove
  button and the whole filter can be removed too. Show a chip only for a
  filter that has a value.

      <.filter_chip label="Role" values={["Admin", "Billing"]} field="role" />

  Removing sends `remove_filter` with `field` (and `value` for one value) or
  `clear_filter` with `field`; handle them in the LiveView, or override the
  events with `on_remove` and `on_clear`.
  """
  attr(:label, :string, required: true)
  attr(:field, :string, required: true)
  attr(:values, :list, required: true)
  attr(:on_remove, :string, default: "remove_filter")
  attr(:on_clear, :string, default: "clear_filter")

  def filter_chip(assigns) do
    ~H"""
    <span
      role="group"
      aria-label={t("%{label} filter", label: @label)}
      class="inline-flex h-6.5 items-center gap-1 rounded-full bg-primary-soft pl-2 pr-0.5 text-xs font-medium text-primary"
    >
      {@label}:
      <span
        :for={value <- @values}
        class="inline-flex h-4.5 items-center gap-px rounded-full border border-primary/30 bg-surface pl-1.5 pr-px text-[11px] font-semibold"
      >
        {value}
        <button
          type="button"
          class="inline-flex size-3.5 cursor-pointer items-center justify-center rounded-full hover:bg-primary-soft"
          phx-click={@on_remove}
          phx-value-field={@field}
          phx-value-value={value}
          aria-label={t("Remove %{label} %{value}", label: @label, value: value)}
        >
          <.icon name="hero-x-mark-micro" class="size-2.5" />
        </button>
      </span>
      <span class="mx-0.5 h-3.5 w-px bg-primary/30" aria-hidden="true"></span>
      <button
        type="button"
        class="inline-flex size-5.5 cursor-pointer items-center justify-center rounded-full hover:bg-surface"
        phx-click={@on_clear}
        phx-value-field={@field}
        aria-label={t("Remove all %{label} filters", label: @label)}
      >
        <.icon name="hero-x-mark-micro" class="size-3" />
      </button>
    </span>
    """
  end

  @doc """
  Page links for a list: `‹ Previous  1 2 3 4 … 79 80  Next ›`. Pass `path`, a
  function from a page number to its URL. Links are plain patches, so a page
  change is one round trip and the URL can be shared.

      <.pagination page={@page} total_pages={@total_pages} path={&~p"/members?page=\#{&1}"} />
  """
  attr(:page, :integer, required: true)
  attr(:total_pages, :integer, required: true)
  attr(:path, :any, required: true, doc: "fn page -> url")
  attr(:compact, :boolean, default: false, doc: "arrows only for Previous and Next")

  def pagination(assigns) do
    assigns = assign(assigns, :window, page_window(assigns.page, assigns.total_pages))

    ~H"""
    <nav
      :if={@total_pages > 1}
      aria-label={t("Pagination")}
      class="flex flex-wrap items-center gap-1.5"
    >
      <.page_link patch={@page > 1 && @path.(@page - 1)} aria-label={t("Previous page")}>
        {if @compact, do: "‹", else: t("‹ Previous")}
      </.page_link>
      <%= for item <- @window do %>
        <span :if={item == :gap} class="min-w-6 text-center text-ink-faint" aria-hidden="true">…</span>
        <.page_link
          :if={item != :gap}
          patch={@path.(item)}
          current={item == @page}
          aria-label={t("Page %{n}", n: item)}
        >
          {item}
        </.page_link>
      <% end %>
      <.page_link patch={@page < @total_pages && @path.(@page + 1)} aria-label={t("Next page")}>
        {if @compact, do: "›", else: t("Next ›")}
      </.page_link>
    </nav>
    """
  end

  @doc """
  The button that opens a filter drawer, with the number of filters in force.
  """
  attr(:drawer, :string, required: true, doc: "the id of the drawer to open")
  attr(:count, :integer, default: 0)

  def filter_button(assigns) do
    ~H"""
    <button type="button" class={button_class("outline", "md")} phx-click={show_drawer(@drawer)}>
      <.icon name="hero-funnel" class="size-4" />
      {t("Filters")}
      <span
        :if={@count > 0}
        class="inline-flex h-5 min-w-5 items-center justify-center rounded-full bg-primary px-1.5 text-xs font-semibold text-on-primary"
      >
        {@count}
      </span>
    </button>
    """
  end

  @doc """
  The bar above a list: a search box, the filters button and a count.

      <.list_toolbar id="role_search" q={@state.q} label="Search roles"
        placeholder="Search by name" drawer="role_filters_drawer" count={ListParams.count(@state)}>
        {tn("%{count} role", "%{count} roles", @total)}
      </.list_toolbar>

  The search sends `search` with `q`. Leave `drawer` out for a list with
  nothing to filter but its text.
  """
  attr(:id, :string, required: true)
  attr(:q, :string, default: "")
  attr(:label, :string, required: true, doc: "the search box's accessible name")
  attr(:placeholder, :string, required: true)
  attr(:drawer, :string, default: nil, doc: "the id of the filters drawer")
  attr(:count, :integer, default: 0, doc: "how many filters are in force")
  slot(:inner_block, doc: "the total, at the right")
  slot(:actions, doc: "extra buttons before the total")

  def list_toolbar(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-3">
      <.form for={%{}} id={@id} phx-change="search" phx-submit="search" class="w-full sm:w-80">
        <div class="relative">
          <.icon
            name="hero-magnifying-glass"
            class="pointer-events-none absolute left-3 top-3 size-4 text-ink-faint"
          />
          <input
            type="search"
            name="q"
            value={@q}
            placeholder={@placeholder}
            aria-label={@label}
            phx-debounce="300"
            class={[control_class(), "pl-9"]}
          />
        </div>
      </.form>
      <.filter_button :if={@drawer} drawer={@drawer} count={@count} />
      {render_slot(@actions)}
      <span class="flex-1"></span>
      <span class="text-sm text-ink-muted">{render_slot(@inner_block)}</span>
    </div>
    """
  end

  @doc """
  The filters in force under a toolbar, with "Clear all". `state` is the map
  `@@WEB_MODULE@@.ListParams.parse/2` returns; each `:chip` is a
  `{label, field, values}` tuple, and only the ones with a value show.
  """
  attr(:state, :map, required: true)
  attr(:clear_path, :string, required: true)
  attr(:chips, :list, required: true, doc: "[{label, field, values}]")

  def applied_filters(assigns) do
    assigns =
      assign(assigns, :chips, Enum.reject(assigns.chips, fn {_, _, values} -> values == [] end))

    ~H"""
    <div :if={@chips != []} id="applied_filters" class="flex flex-wrap items-center gap-1.5">
      <.filter_chip
        :for={{label, field, values} <- @chips}
        label={label}
        field={field}
        values={values}
      />
      <.link patch={@clear_path} class="ml-1 text-xs font-semibold text-primary hover:underline">
        {t("Clear all")}
      </.link>
    </div>
    """
  end

  @doc "The foot of a filters drawer: \"Reset all\", Cancel and Apply."
  attr(:drawer, :string, required: true)
  attr(:reset_path, :string, required: true)

  def filter_actions(assigns) do
    ~H"""
    <div class="flex items-center justify-between border-t border-line pt-4">
      <.link
        patch={@reset_path}
        phx-click={hide_drawer(@drawer)}
        class="text-sm font-semibold text-primary hover:underline"
      >
        {t("Reset all")}
      </.link>
      <div class="flex gap-2">
        <button type="button" phx-click={hide_drawer(@drawer)} class={button_class("outline")}>
          {t("Cancel")}
        </button>
        <.button variant="primary" phx-click={hide_drawer(@drawer)}>
          {t("Apply filters")}
        </.button>
      </div>
    </div>
    """
  end

  @doc """
  "Showing 11 to 20 of 79" with the page links, for the foot of a list. `info`
  is the map `@@WEB_MODULE@@.ListParams.paginate/3` returns.
  """
  attr(:info, :map, required: true)
  attr(:path, :any, required: true, doc: "fn page -> url")

  def list_footer(assigns) do
    ~H"""
    <div :if={@info.total_pages > 1} class="flex flex-wrap items-center justify-between gap-3">
      <span class="text-sm text-ink-muted">
        {t("Showing %{from} to %{to} of %{total}",
          from: @info.from,
          to: @info.to,
          total: @info.total
        )}
      </span>
      <.pagination page={@info.page} total_pages={@info.total_pages} path={@path} />
    </div>
    """
  end

  attr(:patch, :any, required: true)
  attr(:current, :boolean, default: false)
  attr(:rest, :global)
  slot(:inner_block, required: true)

  defp page_link(assigns) do
    ~H"""
    <.link
      :if={@patch}
      patch={@patch}
      aria-current={@current && "page"}
      class={[
        "inline-flex h-9 min-w-9 items-center justify-center rounded-field border px-2.5 text-[13px] font-semibold transition-colors",
        @current && "border-primary bg-primary text-on-primary",
        !@current && "border-line-strong bg-surface text-ink hover:bg-surface-muted"
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.link>
    <span
      :if={!@patch}
      class="inline-flex h-9 min-w-9 items-center justify-center rounded-field border border-line bg-surface-muted px-2.5 text-[13px] font-semibold text-ink-faint"
      {@rest}
      aria-disabled="true"
    >
      {render_slot(@inner_block)}
    </span>
    """
  end

  @doc """
  The page numbers to show, with `:gap` where some are left out. The first
  page of 80 gives `[1, 2, 3, 4, :gap, 79, 80]`.
  """
  def page_window(_page, total) when total <= 7, do: Enum.to_list(1..max(total, 1))
  def page_window(page, total) when page <= 3, do: [1, 2, 3, 4, :gap, total - 1, total]

  def page_window(page, total) when page >= total - 2,
    do: [1, 2, :gap, total - 3, total - 2, total - 1, total]

  def page_window(page, total), do: [1, :gap, page - 1, page, page + 1, :gap, total]

  ## Choice fields

  @doc """
  A group of options to pick from, for filters and short forms. With
  `multiple`, the options are toggle chips (any number can be on); without it,
  radio buttons (one). Both submit like normal inputs.

      <.choice_group name="role[]" label="Role" multiple options={roles} selected={["admin"]} />
      <.choice_group name="status" label="Status" options={statuses} selected="active" />
  """
  attr(:name, :string, required: true)
  attr(:label, :string, required: true)
  attr(:options, :list, required: true, doc: "[{label, value}] or [value]")
  attr(:selected, :any, default: nil)
  attr(:multiple, :boolean, default: false)
  attr(:hint, :string, default: nil)

  def choice_group(assigns) do
    selected = List.wrap(assigns.selected) |> Enum.map(&to_string/1)

    assigns =
      assign(assigns,
        selected: selected,
        options: Enum.map(assigns.options, &normalize_option/1)
      )

    ~H"""
    <fieldset class="mb-5">
      <legend class="mb-2 text-sm font-semibold text-ink">
        {@label} <span :if={@hint} class="font-normal text-ink-faint">{@hint}</span>
      </legend>
      <div class={["flex flex-wrap", @multiple && "gap-2", !@multiple && "gap-x-5 gap-y-2"]}>
        <label
          :for={{text, value} <- @options}
          class={[
            "cursor-pointer text-sm",
            @multiple &&
              "has-[:checked]:border-primary has-[:checked]:bg-primary-soft has-[:checked]:font-semibold has-[:checked]:text-primary has-[:focus-visible]:outline-2 has-[:focus-visible]:outline-offset-2 has-[:focus-visible]:outline-focus inline-flex h-8.5 items-center rounded-full border border-line-strong bg-surface px-3.5",
            !@multiple && "inline-flex items-center gap-2 text-ink"
          ]}
        >
          <input
            type={if @multiple, do: "checkbox", else: "radio"}
            name={@name}
            value={value}
            checked={value in @selected}
            class={if @multiple, do: "sr-only", else: "size-[18px] accent-primary"}
          />
          {text}
        </label>
      </div>
    </fieldset>
    """
  end

  defp normalize_option({text, value}), do: {text, to_string(value)}
  defp normalize_option(value), do: {to_string(value), to_string(value)}

  @doc """
  A select with a search box, for a list too long to scroll: Team, Country.
  Type to narrow the options. With `multiple`, each choice becomes a token in
  the box; without, picking one closes the list.

  The options are real checkboxes or radio buttons, so the form submits
  without any script, and the small hook below only adds the search, the
  keyboard handling and the tokens. The options are filtered in the browser;
  for a list too long to send whole, narrow it on the server with the
  `phx-change` of the form.

      <.combobox id="team" name="team[]" label="Team" multiple options={teams} selected={["design"]} />
  """
  attr(:id, :string, required: true)
  attr(:name, :string, required: true)
  attr(:label, :string, required: true)
  attr(:options, :list, required: true, doc: "[{label, value}] or [value]")
  attr(:selected, :any, default: nil)
  attr(:multiple, :boolean, default: false)
  attr(:placeholder, :string, default: nil)

  def combobox(assigns) do
    selected = List.wrap(assigns.selected) |> Enum.map(&to_string/1)

    assigns =
      assign(assigns,
        selected: selected,
        options: Enum.map(assigns.options, &normalize_option/1)
      )

    ~H"""
    <div id={@id} phx-hook=".Combobox" data-multiple={to_string(@multiple)} class="relative mb-5">
      <label for={"#{@id}-search"} class={@@WEB_MODULE@@.CoreComponents.label_class()}>
        {@label}
        <span class="font-normal text-ink-faint">
          {if @multiple, do: t("Search and pick several"), else: t("Search and pick one")}
        </span>
      </label>
      <div
        data-box
        class="flex min-h-10 flex-wrap items-center gap-1.5 rounded-field border border-line-strong bg-surface px-2.5 py-1 focus-within:outline-2 focus-within:outline-offset-2 focus-within:outline-focus"
      >
        <span data-tokens class="contents"></span>
        <input
          id={"#{@id}-search"}
          type="text"
          role="combobox"
          aria-expanded="false"
          aria-controls={"#{@id}-list"}
          aria-autocomplete="list"
          autocomplete="off"
          placeholder={@placeholder || t("Search…")}
          class="min-w-24 flex-1 border-0 bg-transparent p-0 text-sm text-ink placeholder:text-ink-faint focus:outline-none"
        />
        <.icon name="hero-chevron-up-down" class="size-4 shrink-0 text-ink-muted" />
      </div>
      <div
        id={"#{@id}-list"}
        data-list
        role="listbox"
        aria-multiselectable={to_string(@multiple)}
        class="absolute inset-x-0 top-full z-20 mt-1.5 hidden max-h-64 overflow-y-auto rounded-card border border-line-strong bg-surface py-1 shadow-pop"
      >
        <label
          :for={{text, value} <- @options}
          data-option
          data-text={String.downcase(text)}
          class="flex cursor-pointer items-center gap-2.5 px-3 py-2 text-sm text-ink hover:bg-surface-muted data-[active]:bg-surface-muted"
        >
          <input
            type={if @multiple, do: "checkbox", else: "radio"}
            name={@name}
            value={value}
            checked={value in @selected}
            data-label={text}
            class="size-4 accent-primary"
          />
          <span>{text}</span>
        </label>
        <p data-empty class="hidden px-3 py-2 text-sm text-ink-faint">{t("No match")}</p>
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".Combobox">
        export default {
          mounted() { this.setup() },
          updated() { this.refresh() },
          setup() {
            const el = this.el
            this.multiple = el.dataset.multiple === "true"
            this.search = el.querySelector("input[role=combobox]")
            this.list = el.querySelector("[data-list]")
            this.tokens = el.querySelector("[data-tokens]")
            this.empty = el.querySelector("[data-empty]")

            this.search.addEventListener("focus", () => this.open())
            this.search.addEventListener("input", () => { this.open(); this.filter() })
            this.search.addEventListener("keydown", e => this.keydown(e))
            el.addEventListener("change", e => {
              if (e.target.matches("input[type=checkbox], input[type=radio]")) {
                this.refresh()
                if (!this.multiple) this.close()
              }
            })
            this.onDocClick = e => { if (!el.contains(e.target)) this.close() }
            document.addEventListener("click", this.onDocClick)
            this.refresh()
          },
          destroyed() { document.removeEventListener("click", this.onDocClick) },
          inputs() { return [...this.list.querySelectorAll("input")] },
          visible() { return [...this.list.querySelectorAll("[data-option]")].filter(o => !o.hidden) },
          open() { this.list.classList.remove("hidden"); this.search.setAttribute("aria-expanded", "true") },
          close() {
            this.list.classList.add("hidden")
            this.search.setAttribute("aria-expanded", "false")
            this.search.value = ""
            this.filter()
          },
          filter() {
            const q = this.search.value.trim().toLowerCase()
            this.list.querySelectorAll("[data-option]").forEach(o => { o.hidden = q !== "" && !o.dataset.text.includes(q) })
            this.empty.classList.toggle("hidden", this.visible().length > 0)
            this.setActive(this.visible()[0])
          },
          setActive(opt) {
            this.list.querySelectorAll("[data-active]").forEach(o => o.removeAttribute("data-active"))
            if (opt) { opt.setAttribute("data-active", ""); opt.scrollIntoView({block: "nearest"}) }
          },
          keydown(e) {
            const opts = this.visible()
            const i = opts.findIndex(o => o.hasAttribute("data-active"))
            if (e.key === "ArrowDown") { e.preventDefault(); this.open(); this.setActive(opts[Math.min(i + 1, opts.length - 1)]) }
            else if (e.key === "ArrowUp") { e.preventDefault(); this.setActive(opts[Math.max(i - 1, 0)]) }
            else if (e.key === "Enter" && !this.list.classList.contains("hidden")) {
              e.preventDefault()
              const input = opts[i]?.querySelector("input")
              if (input) { input.checked = this.multiple ? !input.checked : true; input.dispatchEvent(new Event("change", {bubbles: true})) }
            } else if (e.key === "Escape") { this.close() }
            else if (e.key === "Backspace" && this.search.value === "" && this.multiple) {
              const on = this.inputs().filter(i => i.checked).pop()
              if (on) { on.checked = false; on.dispatchEvent(new Event("change", {bubbles: true})) }
            }
          },
          refresh() {
            this.tokens.replaceChildren(...this.inputs().filter(i => i.checked).map(input => {
              const t = document.createElement("span")
              t.className = "inline-flex h-6 items-center gap-1 rounded-full bg-primary-soft pl-2.5 pr-1 text-xs font-semibold text-primary"
              t.append(input.dataset.label)
              if (this.multiple) {
                const b = document.createElement("button")
                b.type = "button"
                b.className = "inline-flex size-4 cursor-pointer items-center justify-center rounded-full hover:bg-surface"
                b.setAttribute("aria-label", "Remove " + input.dataset.label)
                b.textContent = "×"
                b.addEventListener("click", e => { e.stopPropagation(); input.checked = false; input.dispatchEvent(new Event("change", {bubbles: true})) })
                t.append(b)
              }
              return t
            }))
            this.search.placeholder = this.inputs().some(i => i.checked) ? "" : this.search.dataset.placeholder || this.search.placeholder
          }
        }
      </script>
    </div>
    """
  end

  ## Navigation

  @doc """
  The side navigation of the signed-in app. It has two levels at most: a
  link, or a group of links. On a wide screen it can be collapsed to an icon
  rail (a tooltip names a link, a flyout lists a group's pages); the choice is
  kept in the browser (localStorage) and applied before the first paint, so a
  refresh keeps it. On a small screen it is a slide-over opened with
  `show_nav/0`.

  Which link is current is worked out in the browser from the address, so no
  screen has to say where it is. See the script in `root.html.heex`.

      <.sidebar items={[
        %{label: "Dashboard", icon: "hero-home", href: ~p"/"},
        %{key: :members, label: "Members", icon: "hero-users", children: [
          %{label: "Team", href: ~p"/team"},
          %{label: "Billing", href: ~p"/billing"}
        ]}
      ]}>
        <:brand>@@APP_MODULE@@</:brand>
        <:footer>Priya</:footer>
      </.sidebar>
  """
  attr(:items, :list, required: true)
  attr(:label, :string, default: "Main")
  slot(:brand)
  slot(:footer)

  def sidebar(assigns) do
    ~H"""
    <div
      id="sidenav-backdrop"
      class="fixed inset-0 z-30 hidden bg-ink/45 lg:hidden"
      phx-click={hide_nav()}
      aria-hidden="true"
    >
    </div>
    <aside
      id="sidenav"
      class={[
        "flex shrink-0 flex-col gap-5 border-r border-line bg-sidebar px-3.5 py-5 text-on-sidebar transition-[width,transform] motion-reduce:transition-none",
        "max-lg:invisible max-lg:fixed max-lg:inset-y-0 max-lg:left-0 max-lg:z-40 max-lg:w-64 max-lg:-translate-x-full",
        "lg:sticky lg:top-0 lg:z-20 lg:h-screen lg:w-60 lg:sidebar-collapsed:w-[72px] lg:sidebar-collapsed:items-center lg:sidebar-collapsed:px-0"
      ]}
    >
      <div class="flex items-center justify-between px-2 lg:sidebar-collapsed:justify-center lg:sidebar-collapsed:px-0">
        <a href="/" class="flex items-center gap-2.5 text-on-sidebar-strong">
          <.brand_mark size="sm" />
          <span class="text-base font-bold tracking-tight lg:sidebar-collapsed:sr-only">
            {render_slot(@brand)}
          </span>
        </a>
        <button
          type="button"
          class="inline-flex size-8 cursor-pointer items-center justify-center rounded-field hover:bg-sidebar-hover lg:hidden"
          phx-click={hide_nav()}
          aria-label={t("Close menu")}
        >
          <.icon name="hero-x-mark" class="size-5" />
        </button>
      </div>

      <nav
        aria-label={@label}
        class="flex min-h-0 flex-1 flex-col gap-1 overflow-y-auto lg:sidebar-collapsed:items-center lg:sidebar-collapsed:overflow-visible"
      >
        <.nav_item :for={item <- @items} item={item} />
      </nav>

      <div class="flex flex-col gap-1.5 lg:sidebar-collapsed:items-center">
        <button
          type="button"
          data-sidebar-toggle
          data-label-collapse={t("Collapse sidebar")}
          data-label-expand={t("Expand sidebar")}
          aria-label={t("Collapse sidebar")}
          aria-expanded="true"
          aria-controls="sidenav"
          phx-click={JS.dispatch("phx:toggle-sidebar")}
          class="hidden h-10 w-full cursor-pointer items-center gap-3 rounded-field px-3 text-sm font-medium hover:bg-sidebar-hover lg:flex lg:sidebar-collapsed:size-11 lg:sidebar-collapsed:w-11 lg:sidebar-collapsed:justify-center lg:sidebar-collapsed:px-0"
        >
          <.icon
            name="hero-chevron-double-left"
            class="size-5 shrink-0 lg:sidebar-collapsed:rotate-180"
          />
          <span class="lg:sidebar-collapsed:sr-only">{t("Collapse sidebar")}</span>
        </button>
        <div :if={@footer != []} class="px-2 text-on-sidebar-strong lg:sidebar-collapsed:px-0">
          {render_slot(@footer)}
        </div>
      </div>
    </aside>
    """
  end

  attr(:item, :map, required: true)

  defp nav_item(%{item: %{heading: _}} = assigns) do
    ~H"""
    <p class="px-3 pt-3 text-xs font-semibold uppercase tracking-wide text-on-sidebar lg:sidebar-collapsed:hidden">
      {@item.heading}
    </p>
    """
  end

  defp nav_item(%{item: %{children: [_ | _]}} = assigns) do
    assigns = assign(assigns, :gid, "nav-" <> to_string(assigns.item.key))

    ~H"""
    <div id={@gid} data-group data-open="false" class="group/item relative">
      <button
        type="button"
        aria-expanded="false"
        phx-click={
          JS.toggle_attribute({"data-open", "true", "false"}, to: "##{@gid}")
          |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "##{@gid} > button")
        }
        class={[
          "flex h-10 w-full cursor-pointer items-center gap-3 rounded-field px-3 text-sm font-medium text-on-sidebar hover:bg-sidebar-hover",
          "group-data-active/item:font-semibold group-data-active/item:text-on-sidebar-strong",
          "lg:sidebar-collapsed:size-11 lg:sidebar-collapsed:w-11 lg:sidebar-collapsed:justify-center lg:sidebar-collapsed:px-0"
        ]}
      >
        <.icon name={@item.icon} class="size-5 shrink-0" />
        <span class="flex-1 text-left lg:sidebar-collapsed:sr-only">{@item.label}</span>
        <.icon
          name="hero-chevron-down-micro"
          class="size-4 shrink-0 transition-transform group-data-[open=true]/item:rotate-180 lg:sidebar-collapsed:hidden"
        />
      </button>
      <ul class="ml-[21px] mt-0.5 hidden flex-col gap-0.5 border-l border-line pl-2 group-data-[open=true]/item:flex lg:sidebar-collapsed:hidden!">
        <li :for={child <- @item.children}>
          <.nav_link href={child.href} class="h-8.5 px-3 text-[13px]">{child.label}</.nav_link>
        </li>
      </ul>
      <div
        role="group"
        aria-label={@item.label}
        class="absolute left-full top-0 z-50 ml-2 hidden w-56 rounded-card border border-line bg-surface p-2 text-ink shadow-pop lg:sidebar-collapsed:group-hover/item:block lg:sidebar-collapsed:group-focus-within/item:block lg:sidebar-collapsed:group-data-dismissed/item:hidden!"
      >
        <p class="border-b border-line px-3 pb-2 pt-1 text-[13px] font-bold">{@item.label}</p>
        <ul class="mt-1.5 flex flex-col gap-0.5">
          <li :for={child <- @item.children}>
            <a
              href={child.href}
              data-nav
              class="flex h-9 items-center rounded-field px-3 text-sm font-medium text-ink hover:bg-surface-muted aria-[current=page]:bg-primary-soft aria-[current=page]:font-semibold aria-[current=page]:text-primary"
            >
              {child.label}
            </a>
          </li>
        </ul>
      </div>
    </div>
    """
  end

  defp nav_item(assigns) do
    ~H"""
    <div class="group/item relative">
      <.nav_link
        href={@item.href}
        class="h-10 px-3 text-sm lg:sidebar-collapsed:size-11 lg:sidebar-collapsed:w-11 lg:sidebar-collapsed:justify-center lg:sidebar-collapsed:px-0"
        title={@item.label}
      >
        <.icon name={@item.icon} class="size-5 shrink-0" />
        <span class="lg:sidebar-collapsed:sr-only">{@item.label}</span>
      </.nav_link>
      <span
        role="tooltip"
        class="pointer-events-none absolute left-full top-1/2 z-50 ml-3 hidden -translate-y-1/2 whitespace-nowrap rounded-field bg-ink px-2.5 py-1.5 text-xs font-semibold text-surface shadow-pop lg:sidebar-collapsed:group-hover/item:block lg:sidebar-collapsed:group-focus-within/item:block lg:sidebar-collapsed:group-data-dismissed/item:hidden!"
      >
        {@item.label}
      </span>
    </div>
    """
  end

  attr(:href, :string, required: true)
  attr(:class, :string, default: nil)
  attr(:rest, :global)
  slot(:inner_block, required: true)

  defp nav_link(assigns) do
    ~H"""
    <a
      href={@href}
      data-nav
      class={[
        "flex items-center gap-3 rounded-field font-medium text-on-sidebar hover:bg-sidebar-hover",
        "aria-[current=page]:bg-sidebar-active aria-[current=page]:font-semibold aria-[current=page]:text-on-sidebar-strong",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </a>
    """
  end

  @doc "Opens the slide-over navigation on a small screen."
  def show_nav(js \\ %JS{}) do
    js
    |> JS.remove_class("max-lg:-translate-x-full max-lg:invisible", to: "#sidenav")
    |> JS.show(to: "#sidenav-backdrop", display: "block")
  end

  @doc "Closes the slide-over navigation."
  def hide_nav(js \\ %JS{}) do
    js
    |> JS.add_class("max-lg:-translate-x-full max-lg:invisible", to: "#sidenav")
    |> JS.hide(to: "#sidenav-backdrop")
  end
end
