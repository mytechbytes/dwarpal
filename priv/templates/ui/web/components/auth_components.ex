defmodule @@WEB_MODULE@@.AuthComponents do
  @moduledoc "The sign-in and sign-up page, and the buttons for signing in with a provider."
  use Phoenix.Component
  use @@WEB_MODULE@@, :verified_routes
  use Gettext, backend: @@WEB_MODULE@@.Gettext
  import @@WEB_MODULE@@.CoreComponents, only: [icon: 1, button_class: 2]
  import @@WEB_MODULE@@.UIComponents, only: [divider: 1, brand_logo: 1, brand_mark: 1]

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
    <Dwarpal.Web.Brand.style />
    <a
      href="#main"
      class="sr-only focus:not-sr-only focus:absolute focus:left-2 focus:top-2 focus:z-50 rounded-field bg-primary px-4 py-2 text-sm font-semibold text-on-primary"
    >
      {gettext("Skip to content")}
    </a>
    <div class="flex min-h-screen bg-surface">
      <main
        id="main"
        tabindex="-1"
        class="relative flex flex-1 items-center justify-center px-6 py-16"
      >
        <div class="absolute right-4 top-4">
          <@@WEB_MODULE@@.Layouts.theme_toggle />
        </div>
        <div class="w-full max-w-sm space-y-5">
          <a href="/" class="mb-2 inline-flex lg:hidden">
            <.brand_logo name={@@WEB_MODULE@@.AppShell.app_name()} />
          </a>
          {render_slot(@inner_block)}
          <@@WEB_MODULE@@.AppShell.site_links />
        </div>
      </main>
      <aside class="relative hidden w-1/2 flex-col justify-between overflow-hidden bg-brand p-14 text-on-brand lg:flex">
        <%!-- A doorway, for the doorkeeper. --%>
        <svg
          class="pointer-events-none absolute -bottom-8 -right-16 w-[30rem] text-on-brand/15"
          viewBox="0 0 200 240"
          fill="none"
          stroke="currentColor"
          stroke-width="1.5"
          aria-hidden="true"
        >
          <path d="M10 240V100a90 90 0 0 1 180 0v140" />
          <path d="M34 240V104a66 66 0 0 1 132 0v136" />
          <path d="M58 240V108a42 42 0 0 1 84 0v132" />
          <path d="M82 240V112a18 18 0 0 1 36 0v128" />
        </svg>
        <a href="/" class="relative flex items-center gap-2.5 text-on-brand-strong">
          <.brand_mark />
          <span class="text-lg font-bold tracking-tight">
            {@@WEB_MODULE@@.AppShell.app_name()}
          </span>
        </a>
        <div class="relative">
          <p
            :if={@headline}
            class="max-w-md text-4xl font-bold leading-tight tracking-tight text-on-brand-strong"
          >
            {@headline}
          </p>
          <ul :if={@bullet != []} class="mt-7 max-w-md space-y-3.5">
            <li :for={bullet <- @bullet} class="flex items-start gap-3 text-[15px] leading-snug">
              <.icon name="hero-check" class="mt-0.5 size-5 shrink-0 text-on-brand-strong" />
              <span>{render_slot(bullet)}</span>
            </li>
          </ul>
        </div>
        <p class="relative text-[13px]">{gettext("Secured by Dwarpal")}</p>
      </aside>
    </div>
    <@@WEB_MODULE@@.Layouts.flash_group flash={@flash} />
    """
  end

  attr(:providers, :list, required: true)

  attr(:first, :boolean,
    default: false,
    doc: "The buttons come before a form: the \"or\" divider goes below them, not above."
  )

  def provider_buttons(assigns) do
    assigns = assign(assigns, :labels, @labels)

    ~H"""
    <div :if={@providers != []} id="provider_buttons" class="space-y-2">
      <.divider :if={not @first}>or</.divider>
      <.link
        :for={provider <- @providers}
        href={~p"/auth/#{provider}"}
        id={"sign_in_with_#{provider}"}
        class={[button_class("outline", "md"), "w-full"]}
      >
        <.provider_mark provider={provider} /> Continue with {Map.fetch!(@labels, provider)}
      </.link>
      <.divider :if={@first} class="pt-2">or</.divider>
    </div>
    """
  end

  # The providers' marks, in their own colours on both themes (they are drawn
  # for a light and a dark background alike). Decorative: the label names it.
  attr(:provider, :atom, required: true)

  defp provider_mark(%{provider: :google} = assigns) do
    ~H"""
    <svg class="size-5 shrink-0" viewBox="0 0 24 24" aria-hidden="true">
      <path
        fill="#4285F4"
        d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z"
      />
      <path
        fill="#34A853"
        d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z"
      />
      <path
        fill="#FBBC05"
        d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z"
      />
      <path
        fill="#EA4335"
        d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z"
      />
    </svg>
    """
  end

  defp provider_mark(%{provider: :microsoft} = assigns) do
    ~H"""
    <svg class="size-5 shrink-0" viewBox="0 0 24 24" aria-hidden="true">
      <path fill="#F25022" d="M2 2h9.5v9.5H2z" />
      <path fill="#7FBA00" d="M12.5 2H22v9.5h-9.5z" />
      <path fill="#00A4EF" d="M2 12.5h9.5V22H2z" />
      <path fill="#FFB900" d="M12.5 12.5H22V22h-9.5z" />
    </svg>
    """
  end

  defp provider_mark(assigns), do: ~H""
end
