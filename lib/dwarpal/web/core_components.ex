defmodule Dwarpal.Web.CoreComponents do
  @moduledoc """
  Provides core UI components.

  At first glance, this module may seem daunting, but its goal is to provide
  core building blocks for your application, such as tables, forms, and
  inputs. The components consist mostly of markup and are well-documented
  with doc strings and declarative assigns. You may customize and style
  them in any way you want, based on your application growth and needs.

  Styling is plain Tailwind CSS. Colours, radii, shadows and the font come from
  the tokens in `assets/css/theme.css` (`bg-surface`, `text-ink`, `border-line`,
  `bg-primary`, ...), so a component never hard-codes a colour. Edit that file
  to restyle the whole set, light and dark alike.

    * [Tailwind CSS](https://tailwindcss.com) - the utility framework.

    * [Heroicons](https://heroicons.com) - see `icon/1` for usage.

    * [Phoenix.Component](https://phoenix-live-view.hexdocs.pm/Phoenix.Component.html) -
      the component system used by Phoenix. Some components, such as `<.link>`
      and `<.form>`, are defined there.

  """
  use Phoenix.Component
  import Dwarpal.Web.Translate

  alias Phoenix.LiveView.JS

  @doc """
  Renders flash notices.

  ## Examples

      <.flash kind={:info} flash={@flash} />
      <.flash
        id="welcome-back"
        kind={:info}
        phx-mounted={show("#welcome-back") |> JS.remove_attribute("hidden")}
        hidden
      >
        Welcome Back!
      </.flash>
  """
  attr(:id, :string, doc: "the optional id of flash container")
  attr(:flash, :map, default: %{}, doc: "the map of flash messages to display")
  attr(:title, :string, default: nil)
  attr(:kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup")
  attr(:rest, :global, doc: "the arbitrary HTML attributes to add to the flash container")

  slot(:inner_block, doc: "the optional inner block that renders the flash message")

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <div
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@id}
      phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@id}")}
      role="alert"
      class="fixed right-4 top-4 z-50"
      {@rest}
    >
      <div class={[
        "flex w-80 max-w-[calc(100vw-2rem)] items-start gap-3 rounded-card border p-4 text-sm shadow-pop sm:w-96",
        @kind == :info && "border-info/40 bg-info-soft text-info",
        @kind == :error && "border-danger/40 bg-danger-soft text-danger"
      ]}>
        <.icon :if={@kind == :info} name="hero-information-circle" class="size-5 shrink-0" />
        <.icon :if={@kind == :error} name="hero-exclamation-circle" class="size-5 shrink-0" />
        <div class="min-w-0 flex-1 text-wrap">
          <p :if={@title} class="font-semibold">{@title}</p>
          <p>{msg}</p>
        </div>
        <button type="button" class="group self-start cursor-pointer" aria-label={t("close")}>
          <.icon name="hero-x-mark" class="size-5 opacity-60 group-hover:opacity-100" />
        </button>
      </div>
    </div>
    """
  end

  @doc """
  Renders a button with navigation support.

  ## Variants

  `primary`, `secondary`, `danger`, `danger-soft`, `danger-outline`, `ghost`
  and `outline`. With none, a soft
  primary button. `size` is `"md"` (the default) or `"sm"`. `class` adds to the
  styles. With `loading`, the button shows a spinner and ignores clicks.

  ## Examples

      <.button>Send!</.button>
      <.button phx-click="go" variant="primary">Send!</.button>
      <.button navigate={~p"/"}>Home</.button>
      <.button variant="outline" size="sm">Cancel</.button>
  """
  attr(:rest, :global, include: ~w(href navigate patch method download name value disabled type))
  attr(:class, :any, default: nil)

  attr(:variant, :string,
    values: ~w(primary secondary danger danger-soft danger-outline ghost outline)
  )

  attr(:size, :string, default: "md", values: ~w(sm md))
  attr(:loading, :boolean, default: false)
  slot(:inner_block, required: true)

  def button(%{rest: rest} = assigns) do
    assigns =
      assign(assigns, :classes, [
        button_base(),
        button_variant(assigns[:variant]),
        button_size(assigns.size),
        assigns.loading && "pointer-events-none opacity-80",
        assigns.class
      ])

    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class={@classes} aria-busy={@loading && "true"} {@rest}>
        <.icon :if={@loading} name="hero-arrow-path" class="size-4 motion-safe:animate-spin" />
        {render_slot(@inner_block)}
      </.link>
      """
    else
      ~H"""
      <button class={@classes} aria-busy={@loading && "true"} {@rest}>
        <.icon :if={@loading} name="hero-arrow-path" class="size-4 motion-safe:animate-spin" />
        {render_slot(@inner_block)}
      </button>
      """
    end
  end

  @doc """
  The classes of a button, for a link or element that cannot use `<.button>`.

      <a href="/" class={button_class("outline", "sm")}>Back</a>
  """
  def button_class(variant \\ nil, size \\ "md") do
    [button_base(), button_variant(variant), button_size(size)]
  end

  defp button_base do
    "inline-flex cursor-pointer items-center justify-center gap-2 whitespace-nowrap rounded-field border font-semibold " <>
      "transition-colors motion-safe:duration-150 focus-visible:outline-2 focus-visible:outline-offset-2 " <>
      "focus-visible:outline-focus disabled:pointer-events-none disabled:opacity-50"
  end

  defp button_size("sm"), do: "h-8 px-3 text-[13px]"
  defp button_size(_), do: "h-10 px-4 text-sm"

  defp button_variant("primary"),
    do:
      "border-primary bg-primary text-on-primary shadow-card hover:border-primary-hover hover:bg-primary-hover"

  defp button_variant("secondary"),
    do: "border-transparent bg-surface-muted text-ink hover:bg-line"

  defp button_variant("danger"),
    do: "border-danger bg-danger text-surface hover:opacity-90"

  defp button_variant("danger-soft"),
    do: "border-transparent bg-danger-soft text-danger hover:opacity-90"

  defp button_variant("danger-outline"),
    do: "border-danger bg-surface text-danger hover:bg-danger-soft"

  defp button_variant("ghost"),
    do: "border-transparent bg-transparent text-ink-muted hover:bg-surface-muted hover:text-ink"

  defp button_variant("outline"),
    do: "border-line-strong bg-surface text-ink hover:bg-surface-muted"

  defp button_variant(_),
    do: "border-transparent bg-primary-soft text-primary hover:bg-primary-soft/70"

  @doc """
  Renders an input with label and error messages.

  A `Phoenix.HTML.FormField` may be passed as argument,
  which is used to retrieve the input name, id, and values.
  Otherwise all attributes may be passed explicitly.

  ## Types

  This function accepts all HTML input types, considering that:

    * You may also set `type="select"` to render a `<select>` tag

    * `type="checkbox"` is used exclusively to render boolean values

    * For live file uploads, see `Phoenix.Component.live_file_input/1`

  See https://developer.mozilla.org/en-US/docs/Web/HTML/Element/input
  for more information. Unsupported types, such as radio, are best
  written directly in your templates.

  ## Examples

  ```heex
  <.input field={@form[:email]} type="email" />
  <.input name="my-input" errors={["oh no!"]} />
  ```

  ## Select type

  When using `type="select"`, you must pass the `options` and optionally
  a `value` to mark which option should be preselected.

  ```heex
  <.input field={@form[:user_type]} type="select" options={["Admin": "admin", "User": "user"]} />
  ```

  For more information on what kind of data can be passed to `options` see
  [`options_for_select`](https://phoenix-html.hexdocs.pm/Phoenix.HTML.Form.html#options_for_select/2).
  """
  attr(:id, :any, default: nil)
  attr(:name, :any)
  attr(:label, :string, default: nil)
  attr(:value, :any)

  attr(:type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file month number password
               search select tel text textarea time url week hidden)
  )

  attr(:field, Phoenix.HTML.FormField,
    doc: "a form field struct retrieved from the form, for example: @form[:email]"
  )

  attr(:errors, :list, default: [])
  attr(:hint, :string, default: nil, doc: "a line of help shown under the field")
  attr(:checked, :boolean, doc: "the checked flag for checkbox inputs")
  attr(:prompt, :string, default: nil, doc: "the prompt for select inputs")
  attr(:options, :list, doc: "the options to pass to Phoenix.HTML.Form.options_for_select/2")
  attr(:multiple, :boolean, default: false, doc: "the multiple flag for select inputs")
  attr(:class, :any, default: nil, doc: "the input class to use over defaults")
  attr(:error_class, :any, default: nil, doc: "the input error class to use over defaults")

  attr(:rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)
  )

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, fn -> if assigns.multiple, do: field.name <> "[]", else: field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(%{type: "hidden"} = assigns) do
    ~H"""
    <input type="hidden" id={@id} name={@name} value={@value} {@rest} />
    """
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Phoenix.HTML.Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <div class="mb-3">
      <label for={@id} class="flex cursor-pointer items-center gap-2.5 text-sm text-ink">
        <input
          type="hidden"
          name={@name}
          value="false"
          disabled={@rest[:disabled]}
          form={@rest[:form]}
        />
        <input
          type="checkbox"
          id={@id}
          name={@name}
          value="true"
          checked={@checked}
          class={@class || "size-[18px] rounded-[4px] accent-primary"}
          {@rest}
        />{@label}
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div class="mb-3">
      <label for={@id}>
        <span :if={@label} class={label_class()}>{@label}</span>
        <select
          id={@id}
          name={@name}
          class={[@class || control_class(), @errors != [] && (@error_class || "border-danger")]}
          multiple={@multiple}
          {@rest}
        >
          <option :if={@prompt} value="">{@prompt}</option>
          {Phoenix.HTML.Form.options_for_select(@options, @value)}
        </select>
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div class="mb-3">
      <label for={@id}>
        <span :if={@label} class={label_class()}>{@label}</span>
        <textarea
          id={@id}
          name={@name}
          class={[
            @class || [control_class(), "!h-auto min-h-24 py-2"],
            @errors != [] && (@error_class || "border-danger")
          ]}
          {@rest}
        >{Phoenix.HTML.Form.normalize_value("textarea", @value)}</textarea>
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  # All other inputs text, datetime-local, url, password, etc. are handled here...
  def input(assigns) do
    ~H"""
    <div class="mb-3">
      <label for={@id}>
        <span :if={@label} class={label_class()}>{@label}</span>
        <input
          type={@type}
          name={@name}
          id={@id}
          value={Phoenix.HTML.Form.normalize_value(@type, @value)}
          aria-describedby={@hint && "#{@id}_hint"}
          class={[
            @class || control_class(),
            @errors != [] && (@error_class || "border-danger")
          ]}
          {@rest}
        />
      </label>
      <p :if={@hint} id={"#{@id}_hint"} class="mt-1.5 text-xs text-ink-muted">{@hint}</p>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  @doc "The line of help under a new-password field: how long a password has to be."
  def password_hint do
    t("At least %{count} characters.",
      count: Dwarpal.Config.get([:sign_in, :password, :min_length])
    )
  end

  @doc "The classes of a text field, for inputs written by hand."
  def control_class do
    "block h-10 w-full rounded-field border border-line-strong bg-surface px-3 text-sm text-ink " <>
      "placeholder:text-ink-faint focus-visible:outline-2 focus-visible:outline-offset-2 " <>
      "focus-visible:outline-focus disabled:bg-surface-muted read-only:bg-surface-muted"
  end

  @doc "The classes of a field label, for inputs written by hand."
  def label_class, do: "mb-1.5 block text-sm font-semibold text-ink"

  # Helper used by inputs to generate form errors
  defp error(assigns) do
    ~H"""
    <p class="mt-1.5 flex items-center gap-2 text-sm text-danger">
      <.icon name="hero-exclamation-circle" class="size-5" />
      {render_slot(@inner_block)}
    </p>
    """
  end

  @doc """
  Renders a header with title.
  """
  attr(:class, :string, default: nil)

  slot(:inner_block, required: true)
  slot(:subtitle)
  slot(:actions)

  def header(assigns) do
    ~H"""
    <header class={[
      @actions != [] && "flex flex-wrap items-end justify-between gap-x-6 gap-y-3",
      "border-b border-line pb-5",
      @class
    ]}>
      <div>
        <h1 class="text-2xl font-semibold leading-8 tracking-tight text-ink">
          {render_slot(@inner_block)}
        </h1>
        <p :if={@subtitle != []} class="mt-1 text-sm text-ink-muted">
          {render_slot(@subtitle)}
        </p>
      </div>
      <div :if={@actions != []} class="flex flex-wrap items-center gap-2">
        {render_slot(@actions)}
      </div>
    </header>
    """
  end

  @doc """
  Renders a table with generic styling.

  ## Examples

      <.table id="users" rows={@users}>
        <:col :let={user} label="id">{user.id}</:col>
        <:col :let={user} label="username">{user.username}</:col>
      </.table>
  """
  attr(:id, :string, required: true)
  attr(:rows, :list, required: true)
  attr(:row_id, :any, default: nil, doc: "the function for generating the row id")
  attr(:row_click, :any, default: nil, doc: "the function for handling phx-click on each row")

  attr(:row_item, :any,
    default: &Function.identity/1,
    doc: "the function for mapping each row before calling the :col and :action slots"
  )

  attr(:sort, :string, default: nil, doc: "the order in force, see `ListParams.sort/1`")

  attr(:sort_path, :any,
    default: nil,
    doc: "a function from an order to the address that shows it"
  )

  slot :col, required: true do
    attr(:label, :string)
    attr(:class, :string, doc: "extra classes for the header and the cells, e.g. `max-sm:hidden`")
    attr(:sort, :string, doc: "the column's sort key; its heading then orders the list")
  end

  slot(:action, doc: "the slot for showing user actions in the last table column")

  def table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    ~H"""
    <div class="relative overflow-x-auto rounded-card border border-line bg-surface shadow-card">
      <table class="w-full border-collapse text-sm">
        <thead>
          <tr class="border-b border-line text-left text-xs uppercase tracking-wider text-ink-faint">
            <th
              :for={col <- @col}
              class={["px-4 py-3 font-semibold", col[:class]]}
              aria-sort={aria_sort(@sort, col[:sort])}
            >
              <.link
                :if={col[:sort] && @sort_path}
                id={"#{@id}-sort-#{col[:sort]}"}
                patch={@sort_path.(Dwarpal.Web.ListParams.next_sort(@sort, col[:sort]))}
                class="inline-flex items-center gap-1 uppercase hover:text-ink"
              >
                {col[:label]}
                <span :if={aria_sort(@sort, col[:sort])} aria-hidden="true">
                  {if @sort == col[:sort], do: "↑", else: "↓"}
                </span>
              </.link>
              <span :if={!(col[:sort] && @sort_path)}>{col[:label]}</span>
            </th>
            <th :if={@action != []} class="px-4 py-2.5">
              <span class="sr-only">{t("Actions")}</span>
            </th>
          </tr>
        </thead>
        <tbody id={@id} phx-update={is_struct(@rows, Phoenix.LiveView.LiveStream) && "stream"}>
          <tr
            :for={row <- @rows}
            id={@row_id && @row_id.(row)}
            class="border-t border-line transition-colors hover:bg-surface-muted/50"
          >
            <td
              :for={col <- @col}
              phx-click={@row_click && @row_click.(row)}
              class={["px-4 py-3 align-middle", col[:class], @row_click && "hover:cursor-pointer"]}
            >
              {render_slot(col, @row_item.(row))}
            </td>
            <td :if={@action != []} class="w-0 px-4 py-3 font-semibold">
              <div class="flex gap-4">
                <%= for action <- @action do %>
                  {render_slot(action, @row_item.(row))}
                <% end %>
              </div>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  defp aria_sort(_sort, nil), do: nil
  defp aria_sort(key, key), do: "ascending"
  defp aria_sort("-" <> key, key), do: "descending"
  defp aria_sort(_sort, _key), do: nil

  @doc """
  Renders a data list.

  ## Examples

      <.list>
        <:item title="Title">{@post.title}</:item>
        <:item title="Views">{@post.views}</:item>
      </.list>
  """
  slot :item, required: true do
    attr(:title, :string, required: true)
  end

  def list(assigns) do
    ~H"""
    <ul class="divide-y divide-line">
      <li :for={item <- @item} class="py-3">
        <div class="text-sm font-semibold text-ink">{item.title}</div>
        <div class="text-sm text-ink-muted">{render_slot(item)}</div>
      </li>
    </ul>
    """
  end

  @doc """
  Renders a [Heroicon](https://heroicons.com).

  Heroicons come in three styles – outline, solid, and mini.
  By default, the outline style is used, but solid and mini may
  be applied by using the `-solid` and `-mini` suffix.

  You can customize the size and colors of the icons by setting
  width, height, and background color classes.

  Icons are extracted from the `deps/heroicons` directory and bundled within
  your compiled app.css by the plugin in `assets/vendor/heroicons.js`.

  ## Examples

      <.icon name="hero-x-mark" />
      <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
  """
  attr(:name, :string, required: true)
  attr(:class, :any, default: "size-4")

  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} />
    """
  end

  ## JS Commands

  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 300,
      transition:
        {"transition-all ease-out duration-300",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95",
         "opacity-100 translate-y-0 sm:scale-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition:
        {"transition-all ease-in duration-200", "opacity-100 translate-y-0 sm:scale-100",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95"}
    )
  end

  @doc """
  Translates an error message using gettext.
  """
  def translate_error({msg, opts}) do
    # When using gettext, we typically pass the strings we want
    # to translate as a static argument:
    #
    #     # Translate the number of files with plural rules
    #     dngettext("errors", "1 file", "%{count} files", count)
    #
    # However the error messages in our forms and APIs are generated
    # dynamically, so we need to translate them by calling Gettext
    # with our gettext backend as first argument. Translations are
    # available in the errors.po file (as we use the "errors" domain).
    if count = opts[:count] do
      Gettext.dngettext(Dwarpal.Web.Translate.backend(), "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(Dwarpal.Web.Translate.backend(), "errors", msg, opts)
    end
  end

  @doc """
  Translates the errors for a field from a keyword list of errors.
  """
  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end
end
