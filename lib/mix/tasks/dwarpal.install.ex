if Code.ensure_loaded?(Igniter) do
  defmodule Mix.Tasks.Dwarpal.Install do
    @shortdoc "Adds Dwarpal to a Phoenix app: config, migrations, router and screens"

    @moduledoc """
    Adds Dwarpal to a Phoenix app (HI-01).

        mix igniter.install dwarpal

    or, with Dwarpal already in your dependencies:

        mix dwarpal.install

    It shows a diff of everything it changes and asks before writing. Running
    it again changes nothing that is already in place: it creates only the files
    that are missing and never replaces one you have.

    At a terminal it first asks what your app needs: tenants (workspaces) or not,
    and if so shared or personal workspaces; then, for shared workspaces,
    whether to add departments. Say no to tenants and it asks nothing more about
    them. Answers are remembered in the config and in the files, so a later run
    does not ask again. Every question has a flag, and `--yes` takes the
    defaults.

    Igniter is added to your dev dependencies when it is not there.

    What it does:

      * sets `config :dwarpal` in `config/config.exs` (`repo`, `endpoint`,
        `mailer`, `pubsub`, `email`), keeping any value you already set. An app
        that had no `repo` set yet also gets `reauth: [enabled: true]`;
      * copies the migrations into `priv/repo/migrations`;
      * adds `import Dwarpal.Auth`, `import Dwarpal.Workspaces.Plugs` and
        `import MyAppWeb.DwarpalRouter` to your router, `plug
        :fetch_current_scope_for_user` and `plug Dwarpal.Locale` to the
        `:browser` pipeline, an `:api_authenticated` pipeline (and `:api` if
        missing) for the API-token routes, and `dwarpal_routes()` before the
        first scope;
        with `--tenancy none`, `Dwarpal.Workspaces.Plugs` is not imported and
        the call is `dwarpal_routes(:none)`, and with `personal` it is
        `dwarpal_routes(:personal)`;
      * runs `mix dwarpal.gen.ui` to copy the screens, components,
        translations and emails, and imports `MyAppWeb.UIComponents` and
        `Dwarpal.Components` in your web module's `html_helpers`.

    ## Adding workspaces later

    Start with `--tenancy none` and, when you need workspaces, run it again:

        mix dwarpal.install --tenancy workspaces

    It copies the migrations that are missing (after the ones you have), changes
    the routes call to `dwarpal_routes()`, adds the workspace screens, and sets
    `tenancy: :workspaces` in the config. Your own files are not overwritten.
    Then run `mix ecto.migrate`. If you already have users, give each a
    personal workspace with `mix dwarpal.tenancy.backfill`, and move your own
    tables from users to workspaces with `Dwarpal.Migration.adopt_table/2`.
    Going back to `none` is done by hand; the installer refuses.

    ## Options

      * `--tenancy` - `none`, `personal` or `workspaces`. Defaults to `tenancy`
        in your `config :dwarpal` when it is set, and to `workspaces`. It is
        written to the config. With `none` you get sign-in and the account
        only: no workspace tables, screens or routes. See `Dwarpal.Tenancy`.
      * `--departments` / `--no-departments` - copy departments into your app as
        source you own (the context, schemas, migrations, screens and tests; see
        `mix dwarpal.gen.departments`), or not. Without either it asks, at a
        terminal, only for shared workspaces and only when departments are not
        already there; it does not add them with `--yes`, in CI or with no
        terminal.
      * `--no-ui` - skip `mix dwarpal.gen.ui`; copy the screens later. The
        router then gets neither `import MyAppWeb.DwarpalRouter` nor the
        `dwarpal_routes` call, since the module that defines them comes with
        the screens. After `mix dwarpal.gen.ui`, or after you write that module
        yourself, run `mix dwarpal.install` again to add them.
      * `--no-locale-plug` - do not add `plug Dwarpal.Locale`. Use it when your
        app has its own locale plug: both assign `:locale` and the second one
        would win.
      * `--layout` / `--no-layout` - replace your application layout with the one
        the screens are designed for (a sidebar, a header and the theme
        toggle), or leave it. Without either it asks at a terminal, and does not
        replace it with `--yes`, in CI or with no terminal. The same change later:
        `mix dwarpal.gen.layout`.
      * `--home` / `--no-home` - replace Phoenix's default home page with a
        short introduction, or leave it. Without either it asks, as above. An app
        with no home page template gets the introduction either way; a home page
        you wrote is never touched.
      * `--yes` - do not ask before writing.

    The logo the screens show is copied to `priv/static/images/logo.webp` and
    `logo-mark.webp`, unless those files exist: replace them with your own.

    Dwarpal replaces the sign-in that `mix phx.gen.auth` writes. If your app
    already has a `fetch_current_scope_for_user` plug from it, remove that
    code first: both define the same functions and the router would not
    compile.
    """
    use Igniter.Mix.Task

    alias Igniter.Code.{Common, Function}
    alias Igniter.Libs.Phoenix, as: IgniterPhoenix
    alias Igniter.Project.{Config, Module}

    @impl Igniter.Mix.Task
    def info(_argv, _composing_task) do
      %Igniter.Mix.Task.Info{
        group: :dwarpal,
        example: "mix igniter.install dwarpal",
        schema: [
          ui: :boolean,
          tenancy: :string,
          locale_plug: :boolean,
          layout: :boolean,
          home: :boolean,
          departments: :boolean
        ],
        defaults: [ui: true, locale_plug: true],
        composes: ["dwarpal.gen.ui", "dwarpal.gen.layout"]
      }
    end

    @impl Igniter.Mix.Task
    def igniter(igniter) do
      app = Igniter.Project.Application.app_name(igniter)
      app_module = Module.module_name_prefix(igniter)
      web_module = IgniterPhoenix.web_module(igniter)
      repo = Module.module_name(igniter, "Repo")
      tenancy = tenancy(igniter)
      departments? = departments?(igniter, tenancy, app)

      igniter
      |> add_igniter_dep()
      |> check_not_going_down(tenancy)
      |> configure(app_module, web_module, repo)
      |> configure_tenancy(tenancy)
      |> add_migrations(repo, tenancy, departments?)
      |> patch_router(web_module, tenancy)
      |> maybe_generate_ui(app_module, web_module, tenancy, departments?)
      |> maybe_home(app, app_module, web_module)
      |> maybe_layout(app_module, web_module, tenancy)
      |> maybe_import_components(web_module)
      |> maybe_patch_css()
      |> maybe_add_banner(web_module)
      |> maybe_add_client_ip(web_module)
      |> notices(app, app_module, tenancy)
    end

    # What was asked for, else what the config says. An app that has not chosen
    # yet is asked, at a terminal: tenants or not, and if so, shared or personal.
    # Without a terminal (CI, `--yes`) it gets the default.
    defp tenancy(igniter) do
      case igniter.args.options[:tenancy] do
        nil ->
          if Application.get_env(:dwarpal, :tenancy) == nil and interactive?(igniter),
            do: ask_tenancy(),
            else: Dwarpal.Tenancy.configured()

        value ->
          Dwarpal.Tenancy.parse!(value)
      end
    end

    defp ask_tenancy do
      cond do
        not ask?(
          "Does your app need tenants (workspaces, such as a team or a company, that own their data)?",
          :yes
        ) ->
          :none

        ask?(
          "Will people share a workspace, with invitations and roles? (No gives each user only a personal workspace)",
          :yes
        ) ->
          :workspaces

        true ->
          :personal
      end
    end

    # Departments are copied into the app as source. Asked only for shared
    # workspaces, and not again once the source is there.
    defp departments?(igniter, tenancy, app) do
      installed? = File.exists?("lib/#{app}/departments.ex")

      cond do
        not Dwarpal.Tenancy.workspaces?(tenancy) or tenancy == :personal -> false
        installed? -> false
        not igniter.args.options[:ui] -> false
        true -> decide_departments(igniter)
      end
    end

    defp decide_departments(igniter) do
      case igniter.args.options[:departments] do
        nil ->
          interactive?(igniter) and
            ask?(
              "Add departments (a department tree, roles with member limits and one manager per person), copied into your app as source you can edit?",
              :no
            )

        answer ->
          answer
      end
    end

    defp ask?(question, default), do: Mix.shell().yes?(question, default: default)

    # The installer needs Igniter to run again later, and the apps that run it
    # without `mix igniter.install` may not list it.
    defp add_igniter_dep(igniter) do
      if Igniter.Project.Deps.has_dep?(igniter, :igniter) do
        igniter
      else
        Igniter.Project.Deps.add_dep(
          igniter,
          {:igniter, "~> 0.6", only: [:dev], runtime: false},
          on_exists: :skip,
          yes?: true
        )
      end
    end

    ## Config

    defp configure(igniter, app_module, web_module, repo) do
      # Read before anything is added: an app that already set Dwarpal up keeps
      # its choice about asking people to sign in again.
      new_install? = not Config.configures_key?(igniter, "config.exs", :dwarpal, [:repo])

      settings = [
        {[:repo], inspect(repo)},
        {[:endpoint], "#{inspect(web_module)}.Endpoint"},
        {[:mailer], inspect(Module.module_name(igniter, "Mailer"))},
        {[:pubsub], inspect(Module.module_name(igniter, "PubSub"))},
        {[:email, :from], ~s({"#{inspect(app_module)}", "no-reply@example.com"})}
      ]

      # Sensitive actions on the generated screens ask for a recent sign-in.
      settings =
        if new_install?, do: settings ++ [{[:reauth], "[enabled: true]"}], else: settings

      settings
      |> Enum.reduce(igniter, fn {path, code}, igniter ->
        Config.configure_new(
          igniter,
          "config.exs",
          :dwarpal,
          path,
          {:code, Sourceror.parse_string!(code)}
        )
      end)
      |> ensure_mailer()
      |> schedule_maintenance()
    end

    # JB-06: with Oban, the daily job goes into its cron plugin.
    defp schedule_maintenance(igniter) do
      app = Igniter.Project.Application.app_name(igniter)
      entry = ~s({"@daily", Dwarpal.Maintenance.Worker})

      cond do
        not Igniter.Project.Deps.has_dep?(igniter, :oban) ->
          Igniter.add_notice(
            igniter,
            "Schedule the daily cleanup: add `Dwarpal.Maintenance.Scheduler` to your " <>
              "supervision tree, after the repo."
          )

        has_cron?(igniter) ->
          Igniter.add_notice(
            igniter,
            "Schedule the daily cleanup: add `#{entry}` to your Oban crontab."
          )

        true ->
          plugin = Sourceror.parse_string!("{Oban.Plugins.Cron, crontab: [#{entry}]}")

          Config.configure(
            igniter,
            "config.exs",
            app,
            [Oban, :plugins],
            {:code, Sourceror.parse_string!("[{Oban.Plugins.Cron, crontab: [#{entry}]}]")},
            updater: &Igniter.Code.List.append_to_list(&1, plugin)
          )
      end
    end

    # An existing crontab is the app's own, so it is not edited.
    defp has_cron?(igniter) do
      igniter = Igniter.include_existing_file(igniter, "config/config.exs")

      case Rewrite.source(igniter.rewrite, "config/config.exs") do
        {:ok, source} -> Rewrite.Source.get(source, :content) =~ "Oban.Plugins.Cron"
        _ -> false
      end
    end

    # Dwarpal sends mail through the configured mailer. An app made with
    # `mix phx.new --no-mailer` has none, and would crash on boot, so add the
    # module and a local adapter that keeps mail in memory. The notices already
    # say to set a real one.
    defp ensure_mailer(igniter) do
      mailer = Module.module_name(igniter, "Mailer")
      {exists?, igniter} = Igniter.Project.Module.module_exists(igniter, mailer)

      if exists? do
        igniter
      else
        app = Igniter.Project.Application.app_name(igniter)

        igniter
        |> Igniter.Project.Module.create_module(mailer, """
        use Swoosh.Mailer, otp_app: #{inspect(app)}
        """)
        |> Config.configure_new(
          "config.exs",
          app,
          [mailer, :adapter],
          {:code, Sourceror.parse_string!("Swoosh.Adapters.Local")}
        )
        |> Config.configure_new("config.exs", :swoosh, [:api_client], false)
        |> Igniter.add_notice(
          "Your app had no mailer, so #{inspect(mailer)} was added with the local adapter " <>
            "(mail is kept in memory and never sent). Set a real adapter before production."
        )
      end
    end

    # Dropping workspaces from an app that has them would leave tables, screens
    # and routes that nothing reads. That is done by hand, so say so instead of
    # half doing it.
    defp check_not_going_down(igniter, :none) do
      case Application.get_env(:dwarpal, :tenancy) do
        nil ->
          igniter

        current ->
          if Dwarpal.Tenancy.workspaces?(Dwarpal.Tenancy.parse!(current)) do
            Igniter.add_issue(igniter, """
            This app is set up with `tenancy: #{inspect(Dwarpal.Tenancy.parse!(current))}`; the installer only adds workspaces, it does not remove them.
            To go back to `:none`, remove the workspace routes, screens and tables yourself, then set `tenancy: :none`.
            """)
          else
            igniter
          end
      end
    end

    defp check_not_going_down(igniter, _tenancy), do: igniter

    # Always written, and changed when `--tenancy` names another mode, so the
    # config and the files copied here agree.
    defp configure_tenancy(igniter, tenancy) do
      Config.configure(
        igniter,
        "config.exs",
        :dwarpal,
        [:tenancy],
        tenancy
      )
    end

    ## Migrations

    defp add_migrations(igniter, repo, tenancy, departments?) do
      dir = "priv/repo/migrations"

      # On disk, and in files this run (or an earlier one in the same session)
      # has already added.
      on_disk = if File.dir?(dir), do: File.ls!(dir), else: []

      in_session =
        igniter.rewrite
        |> Rewrite.sources()
        |> Enum.map(& &1.path)
        |> Enum.filter(&String.starts_with?(&1, dir <> "/"))
        |> Enum.map(&Path.basename/1)

      existing = on_disk ++ in_session
      base = Dwarpal.Migrations.base_seconds(existing)

      core =
        for source <- Dwarpal.Migrations.files(tenancy) do
          {"dwarpal_#{Dwarpal.Migrations.slug(source)}",
           fn -> Dwarpal.Migrations.render(source, repo) end}
        end

      feature =
        if departments? do
          for source <- Dwarpal.Migrations.feature_files(:departments) do
            {Dwarpal.Migrations.feature_slug(:departments, source),
             fn -> Dwarpal.Migrations.render_feature(:departments, source, repo) end}
          end
        else
          []
        end

      (core ++ feature)
      |> Enum.reject(fn {name, _render} ->
        Enum.any?(existing, &String.ends_with?(&1, "_#{name}.exs"))
      end)
      |> Enum.with_index()
      |> Enum.reduce(igniter, fn {{name, render}, offset}, igniter ->
        stamp = timestamp(base + offset)

        Igniter.create_new_file(
          igniter,
          Path.join(dir, "#{stamp}_#{name}.exs"),
          render.(),
          on_exists: :skip
        )
      end)
    end

    defp timestamp(seconds) do
      {{y, m, d}, {hh, mm, ss}} = :calendar.gregorian_seconds_to_datetime(seconds)

      :io_lib.format("~4..0B~2..0B~2..0B~2..0B~2..0B~2..0B", [y, m, d, hh, mm, ss])
      |> to_string()
    end

    ## Router

    defp patch_router(igniter, web_module, tenancy) do
      {igniter, router} = IgniterPhoenix.select_router(igniter)

      if router do
        {igniter, routes?} = routes_module?(igniter, web_module)

        igniter
        |> add_imports(router, web_module, tenancy, routes?)
        |> add_browser_plugs(router)
        |> add_api_pipelines(router)
        |> add_routes_call(router, tenancy, routes?)
      else
        Igniter.add_warning(
          igniter,
          "No Phoenix router found. Add `import #{inspect(web_module)}.DwarpalRouter` and `dwarpal_routes()` to yours."
        )
      end
    end

    # `MyAppWeb.DwarpalRouter` is written by `mix dwarpal.gen.ui`. Importing a
    # module that does not exist stops the router compiling, so with `--no-ui`
    # the import and the routes call wait until the module is there.
    defp routes_module?(igniter, web_module) do
      if igniter.args.options[:ui] do
        {igniter, true}
      else
        case Module.find_module(igniter, Module.parse("#{inspect(web_module)}.DwarpalRouter")) do
          {:ok, {igniter, _source, _zipper}} -> {igniter, true}
          _ -> {igniter, false}
        end
      end
    end

    defp add_imports(igniter, router, web_module, tenancy, routes?) do
      imports =
        [Dwarpal.Auth] ++
          if(Dwarpal.Tenancy.workspaces?(tenancy), do: [Dwarpal.Workspaces.Plugs], else: []) ++
          if(routes?, do: [Module.parse("#{inspect(web_module)}.DwarpalRouter")], else: [])

      Module.find_and_update_module!(igniter, router, fn zipper ->
        zipper =
          Enum.reduce(imports, zipper, fn module, zipper ->
            if imported?(zipper, module), do: zipper, else: add_import(zipper, module)
          end)

        {:ok, zipper}
      end)
    end

    defp imported?(zipper, module) do
      match?(
        {:ok, _},
        Function.move_to_function_call_in_current_scope(zipper, :import, [1, 2], fn call ->
          Function.argument_equals?(call, 0, module)
        end)
      )
    end

    defp add_import(zipper, module) do
      case Function.move_to_function_call(zipper, :use, 2) do
        {:ok, use_call} ->
          use_call
          |> Common.add_code("import #{inspect(module)}", placement: :after)
          |> Sourceror.Zipper.topmost()

        _ ->
          zipper
      end
    end

    defp add_browser_plugs(igniter, router) do
      {igniter, has_pipeline?} = IgniterPhoenix.has_pipeline(igniter, router, :browser)

      if has_pipeline? do
        source = router_source(igniter, router)

        igniter = append_plug(igniter, router, source, "plug :fetch_current_scope_for_user")

        if igniter.args.options[:locale_plug],
          do: append_plug(igniter, router, source, "plug Dwarpal.Locale"),
          else: igniter
      else
        Igniter.add_warning(
          igniter,
          "No :browser pipeline in your router. Add `plug :fetch_current_scope_for_user` (and `plug Dwarpal.Locale`, unless you have your own locale plug) to the pipeline your screens use."
        )
      end
    end

    # The API-token routes (AT-02) pipe through `:api` and `:api_authenticated`
    # in every tenancy mode, so both pipelines must exist. `mix phx.new` already
    # defines `:api`; `:api_authenticated` reads a bearer token (its plugs come
    # from the `Dwarpal.Auth` import added above). Each is added only when
    # absent, so re-running the installer changes nothing.
    defp add_api_pipelines(igniter, router) do
      igniter
      |> ensure_pipeline(router, :api, "plug :accepts, [\"json\"]")
      |> ensure_pipeline(
        router,
        :api_authenticated,
        "plug :fetch_api_token\nplug :require_authenticated_api"
      )
    end

    defp ensure_pipeline(igniter, router, name, contents) do
      case IgniterPhoenix.has_pipeline(igniter, router, name) do
        {igniter, true} ->
          igniter

        {igniter, false} ->
          IgniterPhoenix.add_pipeline(igniter, name, contents,
            router: router,
            warn_on_present?: false
          )
      end
    end

    defp append_plug(igniter, router, source, plug) do
      if String.contains?(source, plug) do
        igniter
      else
        IgniterPhoenix.append_to_pipeline(igniter, :browser, plug, router: router)
      end
    end

    defp router_source(igniter, router) do
      {_igniter, source, _zipper} = Module.find_module!(igniter, router)
      Rewrite.Source.get(source, :content)
    end

    # Adds the call, or changes the one that is there when the mode changed
    # (`dwarpal_routes(:none)` becomes `dwarpal_routes()` when workspaces are
    # added). A call that already says the right thing is left alone.
    defp add_routes_call(igniter, _router, _tenancy, false) do
      Igniter.add_notice(igniter, """
      The router has no `import ...DwarpalRouter` and no `dwarpal_routes` call yet, because
      that module comes with the screens (--no-ui). Run `mix dwarpal.gen.ui`, or write the
      module yourself, then run `mix dwarpal.install` again to add them.
      """)
    end

    defp add_routes_call(igniter, router, tenancy, true) do
      call = routes_call(tenancy)

      Module.find_and_update_module!(igniter, router, fn zipper ->
        case Function.move_to_function_call_in_current_scope(zipper, :dwarpal_routes, [0, 1]) do
          {:ok, existing} ->
            if Sourceror.to_string(existing.node) == call do
              {:ok, zipper}
            else
              {:ok, existing |> Common.replace_code(call) |> Sourceror.Zipper.topmost()}
            end

          _ ->
            place_routes_call(zipper, call)
        end
      end)
    end

    defp routes_call(:none), do: "dwarpal_routes(:none)"
    defp routes_call(:personal), do: "dwarpal_routes(:personal)"
    defp routes_call(_), do: "dwarpal_routes()"

    # Before the first scope, so the sign-in routes win over a catch-all.
    defp place_routes_call(zipper, call) do
      case Function.move_to_function_call_in_current_scope(zipper, :scope, [2, 3, 4]) do
        {:ok, scope} ->
          {:ok, Common.add_code(scope, call, placement: :before)}

        _ ->
          case Function.move_to_function_call(zipper, :use, 2) do
            {:ok, use_call} ->
              {:ok, Common.add_code(use_call, call, placement: :after)}

            _ ->
              {:ok, zipper}
          end
      end
    end

    ## Screens

    defp maybe_generate_ui(igniter, app_module, web_module, tenancy, departments?) do
      if igniter.args.options[:ui] do
        Igniter.add_task(
          igniter,
          "dwarpal.gen.ui",
          [
            "--app",
            inspect(app_module),
            "--web",
            inspect(web_module),
            "--tenancy",
            Atom.to_string(tenancy)
          ] ++ if(departments?, do: ["--departments"], else: [])
        )
      else
        igniter
      end
    end

    ## Home page

    # A short introduction page when the app has none, and in place of Phoenix's
    # own default page when the person agrees. Any other home page is theirs
    # and is left alone.
    @home_template "web/controllers/page_html/home.html.heex"

    defp maybe_home(igniter, app, app_module, web_module) do
      dir = "lib/#{Macro.underscore(web_module)}/controllers"
      path = "#{dir}/page_html/home.html.heex"

      cond do
        not igniter.args.options[:ui] ->
          igniter

        not Igniter.exists?(igniter, "#{dir}/page_html.ex") ->
          igniter

        not Igniter.exists?(igniter, path) ->
          write_home(igniter, path, app, app_module, web_module)

        default_home?(read_content(Igniter.include_existing_file(igniter, path), path)) ->
          if decide(
               igniter,
               :home,
               "Replace Phoenix's default home page with a short introduction?"
             ) do
            write_home(igniter, path, app, app_module, web_module)
          else
            Igniter.add_notice(igniter, """
            Your home page is still Phoenix's default. `mix dwarpal.install --home` (or copying
            `#{@home_template}` from `mix dwarpal.gen.ui --only home`) replaces it with a short introduction.
            """)
          end

        true ->
          igniter
      end
    end

    defp write_home(igniter, path, app, app_module, web_module) do
      names = %{app: app, app_module: inspect(app_module), web_module: inspect(web_module)}

      text =
        Path.join(Dwarpal.UI.template_root(), @home_template)
        |> File.read!()
        |> Dwarpal.UI.render(names)

      if Igniter.exists?(igniter, path) do
        Igniter.update_file(igniter, path, fn source ->
          Rewrite.Source.update(source, :content, text)
        end)
      else
        Igniter.create_new_file(igniter, path, text)
      end
    end

    @doc false
    # Phoenix 1.8's generated home page, recognised by its own tagline.
    def default_home?(content),
      do: String.contains?(content, "Peace of mind from prototype to production")

    ## Application layout

    # Replacing the app's layout is the person's call: it is asked, and the same
    # change is one command (`mix dwarpal.gen.layout`) for later.
    defp maybe_layout(igniter, app_module, web_module, tenancy) do
      if igniter.args.options[:ui] and
           decide(
             igniter,
             :layout,
             "Replace your application layout with Dwarpal's (sidebar, header, theme toggle)?"
           ) do
        Igniter.add_task(igniter, "dwarpal.gen.layout", [
          "--force",
          "--app",
          inspect(app_module),
          "--web",
          inspect(web_module),
          "--tenancy",
          Atom.to_string(tenancy)
        ])
      else
        igniter
      end
    end

    # `--layout` or `--no-layout` (and `--home`, `--no-home`) answer for you.
    # Otherwise it asks at a terminal, and with `--yes`, in CI or with no
    # terminal it does not replace anything.
    defp decide(igniter, key, question) do
      case igniter.args.options[key] do
        nil -> interactive?(igniter) and Mix.shell().yes?(question, default: :no)
        answer -> answer
      end
    end

    defp interactive?(igniter) do
      !igniter.args.options[:yes] and System.get_env("CI") in [nil, ""] and terminal?()
    end

    defp terminal? do
      match?({:ok, _}, :io.columns())
    rescue
      _ -> false
    end

    # The screens use `<.badge>`, `<.can>` and the like, so the web module's
    # `html_helpers` must import them, beside Phoenix's own core components.
    defp maybe_import_components(igniter, web_module) do
      if igniter.args.options[:ui] do
        add_component_imports(igniter, web_module)
      else
        igniter
      end
    end

    defp add_component_imports(igniter, web_module) do
      web = inspect(web_module)
      wanted = ["import #{web}.UIComponents", "import Dwarpal.Components"]

      case Module.find_module(igniter, web_module) do
        {:ok, {igniter, source, _zipper}} ->
          path = Rewrite.Source.get(source, :path)

          igniter =
            Igniter.update_file(igniter, path, fn source ->
              Rewrite.Source.update(source, :content, &insert_imports(&1, web, wanted))
            end)

          missing = Enum.reject(wanted, &String.contains?(read_content(igniter, path), &1))
          warn_about_imports(igniter, path, missing)

        _ ->
          warn_about_imports(igniter, "#{Macro.underscore(web)}.ex", wanted)
      end
    end

    # The screens take their colours, radius and font from `theme.css`. Phoenix's
    # own daisyUI theme would override them, so the plugin goes and the tokens
    # come in. Skipped when the file is not there or already imports the theme.
    @css_path "assets/css/app.css"

    defp maybe_patch_css(igniter) do
      if igniter.args.options[:ui] and Igniter.exists?(igniter, @css_path) do
        Igniter.update_file(igniter, @css_path, fn source ->
          Rewrite.Source.update(source, :content, &patch_css/1)
        end)
      else
        igniter
      end
    end

    @doc false
    def patch_css(content) do
      if String.contains?(content, "./theme.css") do
        content
      else
        content
        |> String.replace(~r{/\*[^*]*daisyUI[^*]*\*/\n}, "")
        |> String.replace(~r{@plugin "daisyui/[^"]+" \{.*?\n\}\n}s, "")
        |> String.replace(
          ~r{(@import "tailwindcss"[^;]*;\n)},
          "\\1@import \"./theme.css\";\n",
          global: false
        )
      end
    end

    # The impersonation banner goes at the top of the app layout, so an operator
    # who is viewing as someone else always sees it and can stop. Skipped when
    # the layout is not Phoenix's `app/1` or already has the banner.
    defp maybe_add_banner(igniter, web_module) do
      path = "lib/#{Macro.underscore(web_module)}/components/layouts.ex"

      if Igniter.exists?(igniter, path) do
        Igniter.update_file(igniter, path, fn source ->
          Rewrite.Source.update(source, :content, &add_banner/1)
        end)
      else
        igniter
      end
    end

    @banner "<Dwarpal.Components.impersonation_banner current_scope={@current_scope} />"

    @doc false
    def add_banner(content) do
      if String.contains?(content, "impersonation_banner") do
        content
      else
        String.replace(
          content,
          ~r/(def app\(assigns\) do\n(?:.*\n)*?\s*~H"""\n)(\s*)/,
          "\\1\\2#{@banner}\n\\2",
          global: false
        )
      end
    end

    defp read_content(igniter, path),
      do: igniter.rewrite |> Rewrite.source!(path) |> Rewrite.Source.get(:content)

    # After the `import MyAppWeb.CoreComponents` line that Phoenix generates,
    # with its indentation, skipping any line already there.
    defp insert_imports(content, web, wanted) do
      lines = Enum.reject(wanted, &String.contains?(content, &1))
      core = Regex.compile!("^([ \\t]*)import #{Regex.escape(web)}\\.CoreComponents[ \\t]*$", "m")

      with [_ | _] <- lines,
           [[line, indent]] <- Regex.scan(core, content) do
        added = Enum.map_join(lines, "", &"\n#{indent}#{&1}")
        String.replace(content, line, line <> added, global: false)
      else
        _ -> content
      end
    end

    defp warn_about_imports(igniter, _path, []), do: igniter

    defp warn_about_imports(igniter, path, missing) do
      Igniter.add_warning(igniter, """
      Dwarpal could not find `import ...CoreComponents` in #{path}. Add these to the `html_helpers` function there, or the screens will not compile:

      #{Enum.map_join(missing, "\n", &"    #{&1}")}
      """)
    end

    # Behind a proxy every visitor has the proxy's address. Which proxies to
    # trust is the app's to say, so the plug goes in commented out.
    defp maybe_add_client_ip(igniter, web_module) do
      path = "lib/#{Macro.underscore(web_module)}/endpoint.ex"

      if Igniter.exists?(igniter, path) do
        Igniter.update_file(igniter, path, fn source ->
          Rewrite.Source.update(source, :content, &add_client_ip/1)
        end)
      else
        igniter
      end
    end

    @client_ip_comment """
      # Behind a reverse proxy, uncomment this so that rate limits and the audit
      # log see each visitor, and add :x_headers to the sockets' connect_info.
      # See `Dwarpal.Plug.ClientIP`; behind Cloudflare it takes
      # `trusted: [:private, :cloudflare], header: "cf-connecting-ip"`.
      #
      # def call(conn, opts) do
      #   client_ip = Dwarpal.Plug.ClientIP.init(trusted: [:private])
      #   conn |> Dwarpal.Plug.ClientIP.call(client_ip) |> super(opts)
      # end
    """

    @doc false
    def add_client_ip(content) do
      if String.contains?(content, "Dwarpal.Plug.ClientIP") do
        content
      else
        String.replace(
          content,
          ~r{(^[ \t]*use Phoenix\.Endpoint,[^\n]*\n)}m,
          "\\1\n" <> @client_ip_comment,
          global: false
        )
      end
    end

    defp notices(igniter, app, app_module, tenancy) do
      Igniter.add_notice(igniter, """
      Dwarpal is set up in #{inspect(app_module)} (#{app}). To finish:

        1. mix ecto.migrate
        2. #{config_step(tenancy)}
        3. Use `<Layouts.app flash={@flash} current_scope={@current_scope}>` in
           your layout, as Phoenix 1.8 generates it. The impersonation banner
           was added at the top of `Layouts.app/1`.
           (`assets/css/app.css` now imports `theme.css` and no longer loads
           daisyUI; check it, and drop `:daisyui` from your deps if you like.)
        4. mix gettext.extract --merge   (after you change any text)

      Your own logo: replace `priv/static/images/logo.webp` and `logo-mark.webp`.
      Your application layout: `mix dwarpal.gen.layout` replaces it with the one
      the screens are designed for (it asks before replacing a changed file).
      """)
    end

    defp config_step(tenancy) do
      if Dwarpal.Tenancy.workspaces?(tenancy) do
        "In config, set :mailer and :email, :from for real, and in production\n       an `rls: [enabled: true]` database role (see the Dwarpal guides)."
      else
        "In config, set :mailer and :email, :from for real. With no workspaces\n       there is no row-level security, so no extra database role is needed."
      end
    end
  end
else
  defmodule Mix.Tasks.Dwarpal.Install do
    @shortdoc "Adds Dwarpal to a Phoenix app (needs Igniter)"

    @moduledoc """
    Adds Dwarpal to a Phoenix app. It needs Igniter. Run

        mix igniter.install dwarpal

    or add `{:igniter, "~> 0.6", only: [:dev], runtime: false}` to your
    dependencies and run `mix deps.get` first.
    """
    use Mix.Task

    @impl Mix.Task
    def run(_args) do
      Mix.raise("""
      mix dwarpal.install needs Igniter. Run `mix igniter.install dwarpal`, or add
      {:igniter, "~> 0.6", only: [:dev], runtime: false} to your dependencies,
      run `mix deps.get`, and try again.
      """)
    end
  end
end
