defmodule @@WEB_MODULE@@.UIComponents do
  @moduledoc """
  The rest of the component set the screens are built from (UI-03): badge,
  avatar, card, tabs, dialog and dropdown menu. `@@WEB_MODULE@@.CoreComponents`
  has the button, input (text, select, checkbox), table and toast (flash).

  Everything is styled with daisyUI classes, which read CSS variables such as
  `--color-primary` and `--color-base-100`. Set those in `assets/css/app.css`
  to restyle the whole set, for light and dark themes alike (UI-05). Nothing
  here hard-codes a colour.

  Every interactive component is keyboard-operable and labelled, and the
  dialog keeps focus inside while it is open (UI-04).
  """
  use Phoenix.Component
  use Gettext, backend: @@WEB_MODULE@@.Gettext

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
    <span class={["badge", badge_class(@variant), @class]} {@rest}>
      {render_slot(@inner_block)}
    </span>
    """
  end

  # Solid colours, each with its own content colour: the soft variants did not
  # reach the 4.5:1 contrast ratio in every theme (checked with axe).
  defp badge_class("neutral"), do: "bg-base-300 text-base-content border-base-300"
  defp badge_class("primary"), do: "badge-primary"
  defp badge_class("success"), do: "badge-success"
  defp badge_class("warning"), do: "badge-warning"
  defp badge_class("error"), do: "badge-error"
  defp badge_class("info"), do: "badge-info"

  @doc """
  A round picture, or the initials of `name` when there is none. The picture
  has empty alt text because the name is always shown next to it.

      <.avatar name={@user.name} email={@user.email} src={@user.avatar_url} />
  """
  attr(:name, :string, default: nil)
  attr(:email, :string, default: nil)
  attr(:src, :string, default: nil)
  attr(:size, :string, default: "md", values: ~w(sm md lg))
  attr(:rest, :global)

  def avatar(assigns) do
    assigns = assign(assigns, :initials, initials(assigns.name, assigns.email))

    ~H"""
    <div class="avatar avatar-placeholder" {@rest}>
      <div :if={@src} class={["rounded-full", avatar_size(@size)]}>
        <img src={@src} alt="" />
      </div>
      <div
        :if={!@src}
        class={["rounded-full bg-neutral text-neutral-content", avatar_size(@size)]}
        aria-hidden="true"
      >
        <span>{@initials}</span>
      </div>
    </div>
    """
  end

  defp avatar_size("sm"), do: "w-8 text-xs"
  defp avatar_size("md"), do: "w-10 text-sm"
  defp avatar_size("lg"), do: "w-16 text-xl"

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
    <section id={@id} class={["card card-border bg-base-100", @class]} {@rest}>
      <div class="card-body">
        <h2 :if={@title != []} class="card-title">{render_slot(@title)}</h2>
        {render_slot(@inner_block)}
        <div :if={@actions != []} class="card-actions justify-end">{render_slot(@actions)}</div>
      </div>
    </section>
    """
  end

  @doc """
  Navigation tabs: each is a link, and the current one is marked for screen
  readers.

      <.tabs label={gettext("Account")}>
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
    <nav aria-label={@label} class="tabs tabs-border mb-4">
      <.link
        :for={tab <- @tab}
        navigate={tab.navigate}
        class={["tab", tab[:active] && "tab-active"]}
        aria-current={tab[:active] && "page"}
      >
        {render_slot(tab)}
      </.link>
    </nav>
    """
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
      class="modal modal-open hidden"
      role="dialog"
      aria-modal="true"
      aria-labelledby={"#{@id}-title"}
      phx-mounted={@show && show_dialog(@id)}
      phx-remove={hide_dialog(@id)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
    >
      <.focus_wrap
        id={"#{@id}-focus"}
        class="modal-box"
        phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
        phx-key="escape"
      >
        <button
          type="button"
          class="btn btn-sm btn-circle btn-ghost absolute right-2 top-2"
          phx-click={JS.exec("data-cancel", to: "##{@id}")}
          aria-label={gettext("Close")}
        >
          ✕
        </button>
        <h3 id={"#{@id}-title"} class="text-lg font-semibold">{render_slot(@title)}</h3>
        <div class="py-4">{render_slot(@inner_block)}</div>
        <div :if={@actions != []} class="modal-action">{render_slot(@actions)}</div>
      </.focus_wrap>
      <div class="modal-backdrop" phx-click={JS.exec("data-cancel", to: "##{@id}")}></div>
    </div>
    """
  end

  @doc "Opens the dialog `id` and moves focus into it."
  def show_dialog(js \\ %JS{}, id) do
    js
    |> JS.remove_class("hidden", to: "##{id}")
    |> JS.focus_first(to: "##{id}-focus")
  end

  @doc "Closes the dialog `id` and returns focus to what opened it."
  def hide_dialog(js \\ %JS{}, id) do
    js
    |> JS.add_class("hidden", to: "##{id}")
    |> JS.pop_focus()
  end

  @doc """
  A button that opens a list of actions. Escape or a click outside closes it.

      <.dropdown id="row-1" label={gettext("Actions")}>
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
  end

  def dropdown(assigns) do
    ~H"""
    <div class="relative inline-block">
      <button
        type="button"
        id={"#{@id}-button"}
        class="btn btn-ghost btn-sm"
        aria-haspopup="menu"
        aria-controls={"#{@id}-menu"}
        aria-label={@label}
        phx-click={toggle_menu(@id)}
      >
        <%= if @trigger == [] do %>
          <span aria-hidden="true">⋯</span>
        <% else %>
          {render_slot(@trigger)}
        <% end %>
      </button>
      <ul
        id={"#{@id}-menu"}
        role="menu"
        aria-labelledby={"#{@id}-button"}
        class="hidden absolute right-0 z-10 menu bg-base-100 rounded-box shadow w-48"
        phx-click-away={close_menu(@id)}
        phx-window-keydown={close_menu(@id)}
        phx-key="escape"
      >
        <li :for={item <- @item} role="none">
          <.link
            :if={item[:navigate]}
            role="menuitem"
            navigate={item.navigate}
          >
            {render_slot(item)}
          </.link>
          <button
            :if={!item[:navigate]}
            type="button"
            role="menuitem"
            phx-click={item[:"phx-click"]}
            phx-value-id={item[:"phx-value-id"]}
          >
            {render_slot(item)}
          </button>
        </li>
      </ul>
    </div>
    """
  end

  defp toggle_menu(id) do
    JS.toggle(to: "##{id}-menu")
    |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "##{id}-button")
  end

  defp close_menu(id) do
    JS.hide(to: "##{id}-menu")
    |> JS.set_attribute({"aria-expanded", "false"}, to: "##{id}-button")
  end
end
