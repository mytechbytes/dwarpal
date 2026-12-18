defmodule @@WEB_MODULE@@.AuthComponents do
  @moduledoc "The sign-in and sign-up page, and the buttons for signing in with a provider."
  use Phoenix.Component
  use @@WEB_MODULE@@, :verified_routes
  use Gettext, backend: @@WEB_MODULE@@.Gettext
  import @@WEB_MODULE@@.CoreComponents, only: [icon: 1, button_class: 2]
  import @@WEB_MODULE@@.UIComponents, only: [divider: 1]

  @labels %{google: "Google", microsoft: "Microsoft"}

  @doc """
  The sign-in and sign-up page: the form on one side, a brand panel on the
  other (the panel is hidden on a small screen).

  ## Examples

      <@@WEB_MODULE@@.AuthComponents.auth_page flash={@flash} headline="Welcome back">
        <:bullet>Passkeys and single sign-on built in</:bullet>
        ...form...
      </Layouts.auth>
  """
  attr(:flash, :map, required: true)
  attr(:headline, :string, default: nil)
  slot(:bullet)
  slot(:inner_block, required: true)

  def auth_page(assigns) do
    ~H"""
    <a
      href="#main"
      class="sr-only focus:not-sr-only focus:absolute focus:left-2 focus:top-2 focus:z-50 rounded-field bg-primary px-4 py-2 text-sm font-semibold text-on-primary"
    >
      {gettext("Skip to content")}
    </a>
    <div class="flex min-h-screen bg-surface">
      <main id="main" tabindex="-1" class="flex flex-1 items-center justify-center px-6 py-10">
        <div class="w-full max-w-sm space-y-5">
          <a href="/" class="mb-2 flex items-center gap-2.5 lg:hidden">
            <img src={~p"/images/logo.svg"} width="32" alt="" />
            <span class="text-base font-bold tracking-tight text-ink">@@APP_MODULE@@</span>
          </a>
          {render_slot(@inner_block)}
        </div>
      </main>
      <aside class="hidden w-1/2 flex-col justify-between bg-sidebar p-14 text-on-sidebar lg:flex">
        <a href="/" class="flex items-center gap-2.5 text-on-sidebar-strong">
          <img src={~p"/images/logo.svg"} width="32" alt="" />
          <span class="text-lg font-bold tracking-tight">@@APP_MODULE@@</span>
        </a>
        <div>
          <p
            :if={@headline}
            class="max-w-md text-4xl font-bold leading-tight tracking-tight text-on-sidebar-strong"
          >
            {@headline}
          </p>
          <ul :if={@bullet != []} class="mt-7 max-w-md space-y-3.5">
            <li :for={bullet <- @bullet} class="flex items-start gap-3 text-[15px] leading-snug">
              <.icon name="hero-check" class="mt-0.5 size-5 shrink-0 text-on-sidebar-strong" />
              <span>{render_slot(bullet)}</span>
            </li>
          </ul>
        </div>
        <p class="text-[13px]">{gettext("Secured by Dwarpal")}</p>
      </aside>
    </div>
    <@@WEB_MODULE@@.Layouts.flash_group flash={@flash} />
    """
  end

  attr(:providers, :list, required: true)

  def provider_buttons(assigns) do
    assigns = assign(assigns, :labels, @labels)

    ~H"""
    <div :if={@providers != []} id="provider_buttons" class="space-y-2">
      <.divider>or</.divider>
      <.link
        :for={provider <- @providers}
        href={~p"/auth/#{provider}"}
        id={"sign_in_with_#{provider}"}
        class={[button_class("outline", "md"), "w-full"]}
      >
        Continue with {Map.fetch!(@labels, provider)}
      </.link>
    </div>
    """
  end
end
