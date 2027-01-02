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
    live/user_live/enable_sign_in.ex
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
    live/user_live/notifications.ex
    live/user_live/confirm_identity.ex
    controllers/user_oauth_controller.ex
    controllers/user_session_controller.ex
    controllers/user_session_html.ex
    controllers/user_session_html/two_factor.html.heex
    controllers/user_settings_controller.ex
    controllers/avatar_controller.ex
    controllers/enable_sign_in_controller.ex
    controllers/user_api_token_controller.ex
    controllers/impersonation_controller.ex
    live/admin_live/users.ex
    live/admin_live/features.ex
    live/admin_live/overview.ex
    live/admin_live/roles.ex
    live/admin_live/general.ex
    live/admin_live/social.ex
    live/admin_live/security.ex
    live/admin_live/email.ex
    live/admin_live/audit.ex
    controllers/export_controller.ex
    controllers/export_file.ex
  )

  @workspace_screens ~w(
    live/admin_live/workspaces.ex
    live/admin_live/workspace_new.ex
    live/admin_live/workspace_show.ex
    live/workspace_live/api_keys.ex
    live/workspace_live/apps.ex
    live/workspace_live/audit.ex
    live/workspace_live/custom_domains.ex
    live/workspace_live/dashboard.ex
    live/workspace_live/department_form.ex
    live/workspace_live/department_show.ex
    live/workspace_live/departments.ex
    live/workspace_live/domains.ex
    live/workspace_live/index.ex
    live/workspace_live/invitations.ex
    live/workspace_live/members.ex
    live/workspace_live/new.ex
    live/workspace_live/role_form.ex
    live/workspace_live/roles.ex
    live/workspace_live/settings.ex
    live/workspace_live/sso.ex
    live/workspace_live/webhooks.ex
    controllers/invitation_controller.ex
    controllers/invitation_html.ex
    controllers/invitation_html/show.html.heex
    controllers/workspace_controller.ex
    controllers/role_switch_controller.ex
    controllers/audit_controller.ex
    controllers/workspace_export_controller.ex
    components/import_drawer.ex
    controllers/sso_controller.ex
  )

  @components ~w(
    components/core_components.ex
    components/ui_components.ex
    components/auth_components.ex
    components/app_shell.ex
    components/list_params.ex
    components/data_tools.ex
  )

  @screen_gettext ~w(
    default.pot
    en/LC_MESSAGES/default.po
    hi/LC_MESSAGES/default.po
    hi/LC_MESSAGES/errors.po
  )

  @email_gettext ~w(emails.pot en/LC_MESSAGES/emails.po hi/LC_MESSAGES/emails.po)

  # Copied only when asked for, never by a plain `mix dwarpal.gen.ui`: they
  # replace files an app already has (its layout and its home page).
  @optional_groups [:layout, :home, :departments]

  # Features that live in your app as source (`mix dwarpal.gen.departments`),
  # not in the library. A shared file (the members list, the sidebar, the router)
  # carries marker lines for each, and `render/3` keeps or drops those parts.
  @features [:departments]

  # Departments: the context and schemas, the screens and the tests of the
  # parts that need no web test support. Paths are relative to the sample app's
  # `lib/host_app`, `lib/host_app_web` and `test/host_app`.
  @department_lib ~w(
    departments.ex
    departments/department.ex
    departments/grants.ex
    departments/member.ex
    departments/members.ex
    departments/person.ex
    departments/profile.ex
    departments/reporting.ex
    departments/role.ex
    departments/roles.ex
  )

  @department_tests ~w(
    departments/departments_test.exs
    departments/members_test.exs
    departments/profile_test.exs
    departments/reporting_test.exs
    departments/roles_test.exs
    departments/schemas_test.exs
    departments/tables_test.exs
  )

  # The application layout: the sidebar, the header and the page shell, and the
  # root document that loads the theme. `mix dwarpal.gen.layout` copies them.
  @layout_files ~w(
    components/layouts.ex
    components/app_shell.ex
    components/layouts/root.html.heex
  )

  @type group ::
          :screens | :components | :assets | :gettext | :emails | :layout | :home | :departments
  @type entry :: %{
          group: group(),
          tenancy: :core | :workspaces,
          template: Path.t(),
          source: Path.t(),
          target: Path.t()
        }

  @doc "The groups `mix dwarpal.gen.ui` copies when it is given no `--only`."
  @spec groups() :: [group()]
  def groups, do: [:screens, :components, :assets, :gettext, :emails]

  @doc """
  The groups that are copied only when named: `:layout` (the application layout,
  see `mix dwarpal.gen.layout`) and `:home` (a short introduction home page,
  which `mix dwarpal.install` offers to add).
  """
  @spec optional_groups() :: [group()]
  def optional_groups, do: @optional_groups

  @doc "Every group, the optional ones too. The templates are kept in step for all of them."
  @spec all_groups() :: [group()]
  def all_groups, do: groups() ++ @optional_groups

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
        images() ++
        for(f <- @layout_files, do: web(:layout, f)) ++
        [web(:home, "controllers/page_html/home.html.heex")] ++
        for(f <- @department_lib, do: department_file("lib", f)) ++
        for(f <- @department_tests, do: department_file("test", f)) ++
        for(f <- @screen_gettext, do: screen_gettext(f)) ++
        for(f <- @email_gettext, do: gettext(:emails, f, "priv/gettext/#{f}")) ++
        [emails_module()]

    # The theme, fonts and logos go with the components, and on their own too.
    groups = if :components in groups, do: [:assets | groups], else: groups

    all
    |> Enum.filter(&(&1.group in groups or Map.get(&1, :also) in groups))
    |> Enum.filter(&(&1.tenancy == :core or Dwarpal.Tenancy.workspace_screens?(tenancy)))
  end

  # A copy of the package's departments, in the app's own code (not the web
  # layer): kept as `app/...` or `test/...` in the templates.
  defp department_file(root, file) do
    %{
      group: :departments,
      tenancy: :workspaces,
      template: if(root == "lib", do: "app/#{file}", else: "test/#{file}"),
      source: if(root == "lib", do: "lib/dwarpal/#{file}", else: "test/dwarpal/#{file}"),
      target: "#{root}/@@APP@@/#{file}"
    }
  end

  # The screens, components and router are served by the package; a copy is made
  # from there. The home page and the HTML document stay the sample app's.
  @sample_files ~w(controllers/page_html/home.html.heex components/layouts/root.html.heex)

  defp web_source(file) when file in @sample_files, do: "#{@sample}/lib/host_app_web/#{file}"
  defp web_source("dwarpal_router.ex"), do: "lib/dwarpal/web/router.ex"
  defp web_source("components/" <> file), do: "lib/dwarpal/web/#{file}"
  defp web_source(file), do: "lib/dwarpal/web/#{file}"

  defp web(group, file, tenancy \\ :core) do
    %{
      group: group,
      tenancy: tenancy,
      template: "web/#{file}",
      source: web_source(file),
      target: "lib/@@WEB_PATH@@/#{file}"
    }
  end

  # The design tokens: one file with every colour, radius, shadow and the font.
  defp theme do
    %{
      group: :assets,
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
        group: :assets,
        tenancy: :core,
        template: "static/fonts/#{file}",
        source: "#{@sample}/priv/static/fonts/#{file}",
        target: "priv/static/fonts/#{file}"
      }
    end
  end

  # The logo: a full logo and a small mark. An app that already has its own
  # keeps it (`keep: true`), so a later run never puts ours back.
  defp images do
    for file <- ~w(logo.webp logo-mark.webp) do
      %{
        group: :assets,
        tenancy: :core,
        keep: true,
        template: "static/images/#{file}",
        source: "#{@sample}/priv/static/images/#{file}",
        target: "priv/static/images/#{file}"
      }
    end
  end

  # Phoenix's form errors in Hindi are wanted with the package's screens too,
  # where nothing else of the app's is copied.
  defp screen_gettext(file) do
    entry = gettext(:gettext, file, "#{@sample}/priv/gettext/#{file}")

    if String.ends_with?(file, "errors.po"),
      do: Map.put(entry, :also, :assets),
      else: entry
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

  # A copy of a package file is the app's own: under its names, and on its own
  # Gettext backend and verified routes.
  @copied_names [
    {"Dwarpal.Web.Translate.backend()", "@@WEB_MODULE@@.Gettext"},
    {"Dwarpal.Web.default_name()", "\"@@APP_MODULE@@\""},
    {"Dwarpal.Config.get(:endpoint).url()", "@@WEB_MODULE@@.Endpoint.url()"},
    {"Dwarpal.Web.Router", "@@WEB_MODULE@@.DwarpalRouter"},
    {"Module.concat(Dwarpal.Web, module)", "Module.concat(@@WEB_MODULE@@, module)"},
    {"use Dwarpal.Web, :", "use @@WEB_MODULE@@, :"},
    {"import Dwarpal.Web.Paths", "use @@WEB_MODULE@@, :verified_routes"},
    {~r/import Dwarpal\.Web\.Translate, only: \[gettext: 1[^\]]*\]/,
     "use Gettext, backend: @@WEB_MODULE@@.Gettext"},
    {~r/Dwarpal\.Web\.(?!Translate|Paths|Frame|Brand)(?=[A-Z{])/, "@@WEB_MODULE@@."},
    # The package's files name the reader's app `MyApp` in their examples.
    {"MyAppWeb", "@@WEB_MODULE@@"},
    {"MyApp", "@@APP_MODULE@@"}
  ]

  # The sample app's files refer to the package's components by name.
  @component_names [
    {"Dwarpal.Web.CoreComponents", "@@WEB_MODULE@@.CoreComponents"},
    {"Dwarpal.Web.UIComponents", "@@WEB_MODULE@@.UIComponents"}
  ]

  # An app's copy of departments is its own: under its names, reading its repo
  # and always on.
  @department_names [
    {"defp repo, do: Dwarpal.Config.get(:repo)", "defp repo, do: @@APP_MODULE@@.Repo"},
    {"def enabled?, do: Dwarpal.Config.get([:departments, :enabled]) == true",
     "def enabled?,\n    do: :@@APP@@ |> Application.get_env(__MODULE__, []) |> Keyword.get(:enabled, true)"},
    {"config :dwarpal, departments: [enabled: true]", "nothing to switch on"},
    {":dwarpal, Dwarpal.Departments", ":@@APP@@, @@APP_MODULE@@.Departments"},
    {":dwarpal |> Application.get_env(__MODULE__", ":@@APP@@ |> Application.get_env(__MODULE__"},
    {"Dwarpal.DataCase", "@@APP_MODULE@@.DataCase"},
    {"Dwarpal.TestRepo", "@@APP_MODULE@@.Repo"},
    {"Dwarpal.Departments", "@@APP_MODULE@@.Departments"}
  ]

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

  def to_template(%{group: :departments}, text), do: replace(text, @department_names)

  def to_template(entry, text) do
    cond do
      binary?(entry) -> text
      entry[:group] == :gettext -> with_package_words(entry, text)
      String.starts_with?(entry[:source] || "", "lib/dwarpal/web/") -> from_package(entry, text)
      true -> replace(text, @component_names)
    end
  end

  # An app with its own layouts also renders its own HTML document.
  defp from_package(%{template: "web/components/layouts.ex"}, text) do
    text
    |> replace(@copied_names)
    |> String.replace(
      "use @@WEB_MODULE@@, :html\n",
      "use @@WEB_MODULE@@, :html\n\n  embed_templates(\"layouts/*\")\n",
      global: false
    )
  end

  defp from_package(_entry, text), do: replace(text, @copied_names)

  # A copied screen translates through the app's Gettext backend, so the app's
  # catalogue also gets the words the package ships for its own screens.
  defp with_package_words(%{source: source}, text) do
    package = source |> Path.basename() |> String.replace("default", "ui")

    directory =
      case String.split(source, "/gettext/") do
        [_, rest] -> Path.join("priv/gettext", Path.dirname(rest))
        _ -> "priv/gettext"
      end

    path = Path.join(directory, package)

    if Path.basename(source) =~ "default" and File.exists?(path),
      do: merge_catalogues(replace(text, []), File.read!(path)),
      else: replace(text, [])
  end

  defp merge_catalogues(own, package) do
    known = own |> blocks() |> MapSet.new(&message_id/1)

    added =
      package
      |> blocks()
      |> Enum.reject(&(message_id(&1) == nil or MapSet.member?(known, message_id(&1))))
      |> Enum.map(&String.replace(&1, ~r/^#:.*\n/m, ""))

    Enum.join([String.trim_trailing(own) | added], "\n\n") <> "\n"
  end

  defp blocks(catalogue), do: String.split(catalogue, "\n\n", trim: true)

  # The message and its plural, joined back from their lines. The header, whose
  # id is empty, has none.
  defp message_id(entry) do
    case Regex.scan(~r/^msgid(?:_plural)? ((?:".*"\n?)+)/m, entry, capture: :all_but_first) do
      [] ->
        nil

      found ->
        id =
          Enum.map(found, fn [lines] ->
            Regex.scan(~r/"(.*)"/, lines) |> Enum.map(&List.last/1) |> Enum.join()
          end)

        if id == [""], do: nil, else: id
    end
  end

  defp own_departments(text, false), do: text

  defp own_departments(text, true),
    do: String.replace(text, "Dwarpal.Departments", "@@APP_MODULE@@.Departments")

  @doc "Whether the entry is a binary file (a font or an image), copied as it is, with no placeholders."
  def binary?(%{template: template}), do: Path.extname(template) in ~w(.woff2 .webp)

  defp replace(text, more) do
    Enum.reduce(more ++ @placeholders, text, fn {name, token}, acc ->
      String.replace(acc, name, token)
    end)
  end

  @doc "The features that are copied as source and marked in shared files."
  @spec features() :: [atom()]
  def features, do: @features

  @doc """
  Keeps or drops the marked parts of a file for the features that are on.

  A part starts at a line holding `@@IF name@@` and ends at one holding
  `@@END name@@`. With the feature on, the marker lines go and the part stays.
  With it off, the whole part goes. A part may have `@@ELSE name@@` in the
  middle: the lines after it are the code for when the feature is off, kept in
  the sample app as comments starting `# ~ ` so the sample compiles; they are
  uncommented when the feature is off and dropped when it is on.
  """
  @spec strip(String.t(), [atom()]) :: String.t()
  def strip(text, on) do
    if String.contains?(text, "@@IF ") do
      text
      |> String.split("\n")
      |> do_strip(on, nil, [])
      |> Enum.reverse()
      |> Enum.join("\n")
    else
      text
    end
  end

  # state: nil (outside), {:keep | :drop | :uncomment, feature}
  defp do_strip([], _on, _state, acc), do: acc

  defp do_strip([line | rest], on, state, acc) do
    case marker(line) do
      {:if, name} ->
        do_strip(rest, on, {if(name in on, do: :keep, else: :drop), name}, acc)

      {:else, name} ->
        do_strip(rest, on, {if(name in on, do: :drop, else: :uncomment), name}, acc)

      {:end, _name} ->
        do_strip(rest, on, nil, acc)

      nil ->
        case state do
          {:drop, _} ->
            do_strip(rest, on, state, acc)

          {:uncomment, _} ->
            do_strip(rest, on, state, [Regex.replace(~r/^(\s*)# ?~ ?/, line, "\\1") | acc])

          _ ->
            do_strip(rest, on, state, [line | acc])
        end
    end
  end

  defp marker(line) do
    case Regex.run(~r/@@(IF|ELSE|END) (\w+)@@/, line) do
      [_, kind, name] ->
        {kind |> String.downcase() |> String.to_atom(), String.to_existing_atom(name)}

      _ ->
        nil
    end
  end

  @doc """
  Fills the placeholders of a template. `names` has `:app` (an atom or string
  such as `:my_app`), `:app_module` and `:web_module` (such as `MyApp`).

  The third argument is the list of features that are on (see `features/0`);
  the marked parts of the other features are dropped.
  """
  @spec render(
          String.t(),
          %{app: atom() | String.t(), app_module: String.t(), web_module: String.t()},
          [atom()]
        ) :: String.t()
  def render(text, names, features \\ []) do
    web_path = Macro.underscore(names.web_module)

    text
    |> strip(features)
    |> own_departments(:departments in features)
    |> String.replace("@@WEB_MODULE@@", names.web_module)
    |> String.replace("@@APP_MODULE@@", names.app_module)
    |> String.replace("@@WEB_PATH@@", web_path)
    |> String.replace("@@APP@@", to_string(names.app))
  end

  @doc "The sample app's directory, relative to the Dwarpal repository."
  def sample_root, do: @sample
end
