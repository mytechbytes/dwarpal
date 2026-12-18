defmodule Dwarpal.UI do
  @moduledoc """
  The screens, components, translations and email wording that
  `mix dwarpal.gen.ui` copies into your app (UI-02).

  The sample app in `examples/host_app` is the source of the screens: it is
  built and tested like any app, and its files are stored as templates in
  `priv/templates/ui` with the app's names swapped for placeholders. A test
  fails when a template no longer matches its source, and
  `mix run scripts/sync_ui.exs` rewrites them.

  ## Placeholders

  | In the sample app | In a template | In your app |
  | --- | --- | --- |
  | `HostAppWeb` | `@@WEB_MODULE@@` | `MyAppWeb` |
  | `HostApp` | `@@APP_MODULE@@` | `MyApp` |
  | `host_app_web` | `@@WEB_PATH@@` | `my_app_web` |
  | `host_app` | `@@APP@@` | `my_app` |
  """

  @sample "examples/host_app"

  # Longest names first, so `HostAppWeb` is not read as `HostApp` + `Web`.
  @placeholders [
    {"HostAppWeb", "@@WEB_MODULE@@"},
    {"HostApp", "@@APP_MODULE@@"},
    {"host_app_web", "@@WEB_PATH@@"},
    {"host_app", "@@APP@@"}
  ]

  # Screens every app needs: sign-in and the account. The rest are for apps
  # that use workspaces (`Dwarpal.Tenancy`).
  @core_screens ~w(
    dwarpal_router.ex
    live/user_live/confirmation.ex
    live/user_live/confirmation_instructions.ex
    live/user_live/forgot_password.ex
    live/user_live/login.ex
    live/user_live/magic_link.ex
    live/user_live/registration.ex
    live/user_live/reset_password.ex
    live/user_live/sessions.ex
    live/user_live/settings.ex
    live/user_live/two_factor_setup.ex
    live/user_live/passkeys.ex
    live/user_live/api_tokens.ex
    controllers/user_oauth_controller.ex
    controllers/user_session_controller.ex
    controllers/user_session_html.ex
    controllers/user_session_html/two_factor.html.heex
    controllers/user_settings_controller.ex
    controllers/user_api_token_controller.ex
    controllers/impersonation_controller.ex
    live/admin_live/users.ex
  )

  @workspace_screens ~w(
    live/admin_live/workspaces.ex
    live/workspace_live/apps.ex
    live/workspace_live/audit.ex
    live/workspace_live/custom_domains.ex
    live/workspace_live/dashboard.ex
    live/workspace_live/domains.ex
    live/workspace_live/index.ex
    live/workspace_live/invitations.ex
    live/workspace_live/members.ex
    live/workspace_live/new.ex
    live/workspace_live/role_form.ex
    live/workspace_live/roles.ex
    live/workspace_live/settings.ex
    live/workspace_live/sso.ex
    controllers/invitation_controller.ex
    controllers/invitation_html.ex
    controllers/invitation_html/show.html.heex
    controllers/workspace_controller.ex
    controllers/audit_controller.ex
    controllers/sso_controller.ex
  )

  @components ~w(
    components/core_components.ex
    components/ui_components.ex
    components/auth_components.ex
    components/list_params.ex
  )

  @screen_gettext ~w(
    default.pot
    en/LC_MESSAGES/default.po
    hi/LC_MESSAGES/default.po
    hi/LC_MESSAGES/errors.po
  )

  @email_gettext ~w(emails.pot en/LC_MESSAGES/emails.po hi/LC_MESSAGES/emails.po)

  @type group :: :screens | :components | :gettext | :emails
  @type entry :: %{
          group: group(),
          tenancy: :core | :workspaces,
          template: Path.t(),
          source: Path.t(),
          target: Path.t()
        }

  @doc "The groups `mix dwarpal.gen.ui --only` accepts."
  @spec groups() :: [group()]
  def groups, do: [:screens, :components, :gettext, :emails]

  @doc """
  Every file of the given groups (all by default). Each entry has the
  `:template` path under `priv/templates/ui`, the `:source` it is made from
  (relative to the Dwarpal repository) and the `:target` in your app, still
  holding placeholders.

  The second argument is the tenancy mode (`Dwarpal.Tenancy`). The workspace
  and invitation screens belong to `:workspaces` only.
  """
  @spec entries([group()], Dwarpal.Tenancy.t()) :: [entry()]
  def entries(groups \\ groups(), tenancy \\ Dwarpal.Tenancy.default()) do
    all =
      for(f <- @core_screens, do: web(:screens, f)) ++
        for(f <- @workspace_screens, do: web(:screens, f, :workspaces)) ++
        for(f <- @components, do: web(:components, f)) ++
        [theme()] ++
        font() ++
        for(f <- @screen_gettext, do: gettext(:gettext, f, "#{@sample}/priv/gettext/#{f}")) ++
        for(f <- @email_gettext, do: gettext(:emails, f, "priv/gettext/#{f}")) ++
        [emails_module()]

    all
    |> Enum.filter(&(&1.group in groups))
    |> Enum.filter(&(&1.tenancy == :core or Dwarpal.Tenancy.workspace_screens?(tenancy)))
  end

  defp web(group, file, tenancy \\ :core) do
    %{
      group: group,
      tenancy: tenancy,
      template: "web/#{file}",
      source: "#{@sample}/lib/host_app_web/#{file}",
      target: "lib/@@WEB_PATH@@/#{file}"
    }
  end

  # The design tokens: one file with every colour, radius, shadow and the font.
  defp theme do
    %{
      group: :components,
      tenancy: :core,
      template: "assets/css/theme.css",
      source: "#{@sample}/assets/css/theme.css",
      target: "assets/css/theme.css"
    }
  end

  # Inter, served from the app's own static folder, with its licence. Binary
  # files go through the same copy; they hold no placeholders.
  defp font do
    for file <- ~w(InterVariable.woff2 Inter-LICENSE.txt) do
      %{
        group: :components,
        tenancy: :core,
        template: "static/fonts/#{file}",
        source: "#{@sample}/priv/static/fonts/#{file}",
        target: "priv/static/fonts/#{file}"
      }
    end
  end

  defp gettext(group, file, source) do
    %{
      group: group,
      tenancy: :core,
      template: "priv/gettext/#{file}",
      source: source,
      target: "priv/gettext/#{file}"
    }
  end

  defp emails_module do
    %{
      group: :emails,
      tenancy: :core,
      template: "app/emails.ex",
      source: "lib/dwarpal/email/default.ex",
      target: "lib/@@APP@@/emails.ex"
    }
  end

  @doc "Where the templates live."
  @spec template_root() :: Path.t()
  def template_root, do: Application.app_dir(:dwarpal, "priv/templates/ui")

  @doc """
  Turns a source file's text into a template: the sample app's names become
  placeholders. The library's own default email module is also made into
  `MyApp.Emails`, which uses your Gettext backend.
  """
  @spec to_template(entry(), String.t()) :: String.t()
  def to_template(%{template: "app/emails.ex"}, text) do
    text
    |> String.replace("Dwarpal.Email.Default", "@@APP_MODULE@@.Emails")
    |> String.replace(
      "use Gettext, backend: Dwarpal.Gettext",
      "use Gettext, backend: @@WEB_MODULE@@.Gettext"
    )
    |> String.replace(
      "The default email wording, translated through `Dwarpal.Gettext` into the\n  recipient's language (English and Hindi). See `Dwarpal.Email.Templates`.",
      "The wording of the emails Dwarpal sends, translated through your Gettext\n  backend into the recipient's language (English and Hindi). Edit it freely;\n  see `Dwarpal.Email.Templates` for the kinds and their assigns."
    )
  end

  def to_template(entry, text) do
    if binary?(entry), do: text, else: replace_names(text)
  end

  @doc "Whether the entry is a binary file (a font), copied as it is, with no placeholders."
  def binary?(%{template: template}), do: Path.extname(template) in ~w(.woff2)

  defp replace_names(text) do
    Enum.reduce(@placeholders, text, fn {name, token}, acc -> String.replace(acc, name, token) end)
  end

  @doc """
  Fills the placeholders of a template. `names` has `:app` (an atom or string
  such as `:my_app`), `:app_module` and `:web_module` (such as `MyApp`).
  """
  @spec render(String.t(), %{
          app: atom() | String.t(),
          app_module: String.t(),
          web_module: String.t()
        }) ::
          String.t()
  def render(text, names) do
    web_path = Macro.underscore(names.web_module)

    text
    |> String.replace("@@WEB_MODULE@@", names.web_module)
    |> String.replace("@@APP_MODULE@@", names.app_module)
    |> String.replace("@@WEB_PATH@@", web_path)
    |> String.replace("@@APP@@", to_string(names.app))
  end

  @doc "The sample app's directory, relative to the Dwarpal repository."
  def sample_root, do: @sample
end
