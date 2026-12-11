if Code.ensure_loaded?(Igniter) do
  defmodule Mix.Tasks.Dwarpal.Install do
    @shortdoc "Adds Dwarpal to a Phoenix app: config, migrations, router and screens"

    @moduledoc """
    Adds Dwarpal to a Phoenix app (HI-01).

        mix igniter.install dwarpal

    or, with Dwarpal already in your dependencies:

        mix dwarpal.install

    It shows a diff of everything it changes and asks before writing. Running
    it again changes nothing that is already in place.

    What it does:

      * sets `config :dwarpal` in `config/config.exs` (`repo`, `endpoint`,
        `mailer`, `pubsub`, `email`), keeping any value you already set;
      * copies the migrations into `priv/repo/migrations`;
      * adds `import Dwarpal.Auth`, `import Dwarpal.Workspaces.Plugs` and
        `import MyAppWeb.DwarpalRouter` to your router, `plug
        :fetch_current_scope_for_user` and `plug Dwarpal.Locale` to the
        `:browser` pipeline, and `dwarpal_routes()` before the first scope;
        with `--tenancy none`, `Dwarpal.Workspaces.Plugs` is not imported and
        the call is `dwarpal_routes(:none)`, and with `personal` it is
        `dwarpal_routes(:personal)`;
      * runs `mix dwarpal.gen.ui` to copy the screens, components,
        translations and emails.

    ## Options

      * `--tenancy` - `none`, `personal` or `workspaces`. Defaults to `tenancy`
        in your `config :dwarpal` when it is set, and to `workspaces`. It is
        written to the config. With `none` you get sign-in and the account
        only: no workspace tables, screens or routes. See `Dwarpal.Tenancy`.
      * `--no-ui` - skip `mix dwarpal.gen.ui`; copy the screens later.
      * `--yes` - do not ask before writing.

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
        schema: [ui: :boolean, tenancy: :string],
        defaults: [ui: true],
        composes: ["dwarpal.gen.ui"]
      }
    end

    @impl Igniter.Mix.Task
    def igniter(igniter) do
      app = Igniter.Project.Application.app_name(igniter)
      app_module = Module.module_name_prefix(igniter)
      web_module = IgniterPhoenix.web_module(igniter)
      repo = Module.module_name(igniter, "Repo")
      tenancy = tenancy(igniter)

      igniter
      |> configure(app_module, web_module, repo)
      |> configure_tenancy(tenancy)
      |> add_migrations(repo, tenancy)
      |> patch_router(web_module, tenancy)
      |> maybe_generate_ui(app_module, web_module, tenancy)
      |> notices(app, app_module)
    end

    # What was asked for, else what the config says, else the default.
    defp tenancy(igniter) do
      case igniter.args.options[:tenancy] do
        nil -> Dwarpal.Tenancy.configured()
        value -> Dwarpal.Tenancy.parse!(value)
      end
    end

    ## Config

    defp configure(igniter, app_module, web_module, repo) do
      settings = [
        {[:repo], inspect(repo)},
        {[:endpoint], "#{inspect(web_module)}.Endpoint"},
        {[:mailer], inspect(Module.module_name(igniter, "Mailer"))},
        {[:pubsub], inspect(Module.module_name(igniter, "PubSub"))},
        {[:email, :from], ~s({"#{inspect(app_module)}", "no-reply@example.com"})}
      ]

      Enum.reduce(settings, igniter, fn {path, code}, igniter ->
        Config.configure_new(
          igniter,
          "config.exs",
          :dwarpal,
          path,
          {:code, Sourceror.parse_string!(code)}
        )
      end)
    end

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

    defp add_migrations(igniter, repo, tenancy) do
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
      base = :calendar.datetime_to_gregorian_seconds(:calendar.universal_time())

      Dwarpal.Migrations.files(tenancy)
      |> Enum.reject(fn source ->
        Enum.any?(
          existing,
          &String.ends_with?(&1, "_dwarpal_#{Dwarpal.Migrations.slug(source)}.exs")
        )
      end)
      |> Enum.with_index()
      |> Enum.reduce(igniter, fn {source, offset}, igniter ->
        stamp = timestamp(base + offset)
        name = "dwarpal_#{Dwarpal.Migrations.slug(source)}"

        Igniter.create_new_file(
          igniter,
          Path.join(dir, "#{stamp}_#{name}.exs"),
          Dwarpal.Migrations.render(source, repo),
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
        igniter
        |> add_imports(router, web_module, tenancy)
        |> add_browser_plugs(router)
        |> add_routes_call(router, tenancy)
      else
        Igniter.add_warning(
          igniter,
          "No Phoenix router found. Add `import #{inspect(web_module)}.DwarpalRouter` and `dwarpal_routes()` to yours."
        )
      end
    end

    defp add_imports(igniter, router, web_module, tenancy) do
      imports =
        [Dwarpal.Auth] ++
          if(Dwarpal.Tenancy.workspaces?(tenancy), do: [Dwarpal.Workspaces.Plugs], else: []) ++
          [Module.parse("#{inspect(web_module)}.DwarpalRouter")]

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

        igniter
        |> append_plug(router, source, "plug :fetch_current_scope_for_user")
        |> append_plug(router, source, "plug Dwarpal.Locale")
      else
        Igniter.add_warning(
          igniter,
          "No :browser pipeline in your router. Add `plug :fetch_current_scope_for_user` and `plug Dwarpal.Locale` to the pipeline your screens use."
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

    defp add_routes_call(igniter, router, tenancy) do
      Module.find_and_update_module!(igniter, router, fn zipper ->
        if match?(
             {:ok, _},
             Function.move_to_function_call_in_current_scope(zipper, :dwarpal_routes, [0, 1])
           ) do
          {:ok, zipper}
        else
          place_routes_call(zipper, routes_call(tenancy))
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

    defp maybe_generate_ui(igniter, app_module, web_module, tenancy) do
      if igniter.args.options[:ui] do
        Igniter.add_task(igniter, "dwarpal.gen.ui", [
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

    defp notices(igniter, app, app_module) do
      Igniter.add_notice(igniter, """
      Dwarpal is set up in #{inspect(app_module)} (#{app}). To finish:

        1. mix ecto.migrate
        2. In config, set :mailer and :email, :from for real, and in production
           an `rls: [enabled: true]` database role (see the Dwarpal guides).
        3. Use `<Layouts.app flash={@flash} current_scope={@current_scope}>` in
           your layout, as Phoenix 1.8 generates it.
        4. mix gettext.extract --merge   (after you change any text)
      """)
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
