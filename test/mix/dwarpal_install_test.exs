defmodule Mix.Tasks.Dwarpal.InstallTest do
  use ExUnit.Case, async: true

  import Igniter.Test

  defp install(igniter, args \\ []), do: Igniter.compose_task(igniter, "dwarpal.install", args)

  test "adds typst for the PDF downloads, unless there are no screens" do
    assert test_project() |> install() |> diff(only: "mix.exs") =~ "{:typst, \"~> 0.6\"}"
    refute test_project() |> install(["--no-ui"]) |> diff(only: "mix.exs") =~ ":typst"
  end

  # A project made the way `mix phx.new` makes one, with the generated test
  # repo and endpoint names.
  setup_all do
    %{project: phx_test_project()}
  end

  describe "the daily cleanup (JB-06)" do
    test "is added to Oban's cron when the app has Oban", %{project: project} do
      with_oban =
        Igniter.Project.Deps.add_dep(project, {:oban, "~> 2.19"}, yes?: true)

      config = with_oban |> install() |> diff(only: "config/config.exs")
      assert config =~ "Oban.Plugins.Cron"
      assert config =~ "Dwarpal.Maintenance.Worker"
    end

    test "is a notice when the app has no Oban", %{project: project} do
      igniter = install(project)

      assert Enum.any?(igniter.notices, &(&1 =~ "Dwarpal.Maintenance.Scheduler"))
      refute diff(igniter, only: "config/config.exs") =~ "Oban"
    end
  end

  test "asks for a recent sign-in on new installs only", %{project: project} do
    assert diff(install(project), only: "config/config.exs") =~ "reauth: [enabled: true]"

    existing =
      Igniter.Project.Config.configure(project, "config.exs", :dwarpal, [:repo], Test.Repo)

    refute diff(install(existing), only: "config/config.exs") =~ "reauth"
  end

  test "adds the client address plug, commented out", %{project: project} do
    diff = diff(install(project), only: "lib/test_web/endpoint.ex")
    assert diff =~ "# def call(conn, opts) do"
    assert diff =~ "Dwarpal.Plug.ClientIP"

    once = Mix.Tasks.Dwarpal.Install.add_client_ip("  use Phoenix.Endpoint, otp_app: :a\n")
    assert Mix.Tasks.Dwarpal.Install.add_client_ip(once) == once
  end

  test "sets the config", %{project: project} do
    igniter = install(project)

    diff = diff(igniter, only: "config/config.exs")
    assert diff =~ "config :dwarpal"
    assert diff =~ "repo: Test.Repo"
    assert diff =~ "endpoint: TestWeb.Endpoint"
    assert diff =~ "mailer: Test.Mailer"
    assert diff =~ "pubsub: Test.PubSub"
    assert diff =~ ~s(from: {"Test", "no-reply@example.com"})
    assert diff =~ "tenancy: :workspaces"
  end

  test "adds a mailer when the app has none, and leaves an existing one alone", %{
    project: project
  } do
    kept = install(project)
    assert Igniter.Project.Module.module_exists(kept, Test.Mailer) |> elem(0)
    refute Enum.any?(kept.notices, &(&1 =~ "had no mailer"))

    # An app made with --no-mailer: no Mailer module.
    bare = Igniter.rm(project, "lib/test/mailer.ex")
    igniter = install(bare)

    mailer = Rewrite.source!(igniter.rewrite, "lib/test/mailer.ex")
    assert Rewrite.Source.get(mailer, :content) =~ "use Swoosh.Mailer, otp_app: :test"
    config = diff(igniter, only: "config/config.exs")
    # The generated config.exs already has the adapter line, so it is kept.
    assert config =~ "api_client"
    assert Enum.any?(igniter.notices, &(&1 =~ "had no mailer"))
  end

  test "writes the mode that was asked for", %{project: project} do
    diff = project |> install(["--tenancy", "none"]) |> diff(only: "config/config.exs")
    assert diff =~ "tenancy: :none"
    refute diff =~ "tenancy: :workspaces"
  end

  test "copies every migration under the app's repo", %{project: project} do
    igniter = install(project)

    created =
      igniter.rewrite
      |> Rewrite.sources()
      |> Enum.map(& &1.path)
      |> Enum.filter(&String.starts_with?(&1, "priv/repo/migrations/"))

    assert length(created) == length(Dwarpal.Migrations.files())
    assert Enum.any?(created, &String.ends_with?(&1, "_dwarpal_v1_create_accounts.exs"))

    path = Enum.find(created, &String.ends_with?(&1, "_dwarpal_v1_create_accounts.exs"))
    source = Rewrite.source!(igniter.rewrite, path)

    assert Rewrite.Source.get(source, :content) =~
             "defmodule Test.Repo.Migrations.DwarpalV1CreateAccounts"
  end

  test "patches the router", %{project: project} do
    igniter = install(project)

    router =
      igniter.rewrite |> Rewrite.source!("lib/test_web/router.ex") |> Rewrite.Source.get(:content)

    for line <- [
          "import Dwarpal.Auth",
          "import Dwarpal.Workspaces.Plugs",
          "import Dwarpal.Web.Router",
          "dwarpal_routes()"
        ] do
      assert router =~ line
    end

    assert router =~ ~r/plug[ (]:?fetch_current_scope_for_user/
    assert router =~ ~r/plug[ (]Dwarpal\.Locale/

    # The routes come before the app's own scopes.
    {routes_at, _} = :binary.match(router, "dwarpal_routes()")
    {scope_at, _} = :binary.match(router, "scope ")
    assert routes_at < scope_at
  end

  test "asks for the screens to be generated with the app's names", %{project: project} do
    igniter = install(project, ["--copy-ui"])

    assert_has_task(igniter, "dwarpal.gen.ui", [
      "--app",
      "Test",
      "--web",
      "TestWeb",
      "--tenancy",
      "workspaces"
    ])
  end

  describe "--tenancy none" do
    test "copies only the identity migrations", %{project: project} do
      igniter = install(project, ["--tenancy", "none"])

      created =
        igniter.rewrite
        |> Rewrite.sources()
        |> Enum.map(& &1.path)
        |> Enum.filter(&String.starts_with?(&1, "priv/repo/migrations/"))

      assert length(created) == length(Dwarpal.Migrations.files(:none))
      assert Enum.any?(created, &String.ends_with?(&1, "_dwarpal_v1_create_accounts.exs"))
      refute Enum.any?(created, &String.ends_with?(&1, "_dwarpal_v1_create_workspaces.exs"))
    end

    test "calls the routes without workspaces and does not import the workspace plugs", %{
      project: project
    } do
      router =
        project
        |> install(["--tenancy", "none"])
        |> Map.fetch!(:rewrite)
        |> Rewrite.source!("lib/test_web/router.ex")
        |> Rewrite.Source.get(:content)

      assert router =~ "dwarpal_routes(:none)"
      assert router =~ "import Dwarpal.Auth"
      assert router =~ "import Dwarpal.Web.Router"
      refute router =~ "Dwarpal.Workspaces.Plugs"
    end

    test "asks for the screens without workspaces", %{project: project} do
      igniter = install(project, ["--tenancy", "none", "--copy-ui"])

      assert_has_task(igniter, "dwarpal.gen.ui", [
        "--app",
        "Test",
        "--web",
        "TestWeb",
        "--tenancy",
        "none"
      ])
    end

    test "personal calls the personal routes and still imports the workspace plugs", %{
      project: project
    } do
      router =
        project
        |> install(["--tenancy", "personal"])
        |> Map.fetch!(:rewrite)
        |> Rewrite.source!("lib/test_web/router.ex")
        |> Rewrite.Source.get(:content)

      assert router =~ "dwarpal_routes(:personal)"
      assert router =~ "import Dwarpal.Workspaces.Plugs"
    end

    test "changes nothing when run again", %{project: project} do
      applied = project |> install(["--tenancy", "none"]) |> apply_igniter!()
      again = install(applied, ["--tenancy", "none"])
      assert_unchanged(again, ["config/config.exs", "lib/test_web/router.ex"])
    end
  end

  describe "departments" do
    defp migration_names(igniter) do
      igniter.rewrite
      |> Rewrite.sources()
      |> Enum.map(& &1.path)
      |> Enum.filter(&String.starts_with?(&1, "priv/repo/migrations/"))
      |> Enum.map(&Path.basename/1)
    end

    test "are left out unless asked for, and nothing is asked without a terminal", %{
      project: project
    } do
      igniter = install(project)

      refute Enum.any?(migration_names(igniter), &(&1 =~ "_departments_"))
      {"dwarpal.gen.ui", args} = Enum.find(igniter.tasks, &(elem(&1, 0) == "dwarpal.gen.ui"))
      refute "--departments" in args
    end

    test "--departments copies the five migrations and asks the screens task for the source", %{
      project: project
    } do
      igniter = install(project, ["--departments", "--copy-ui"])

      names = migration_names(igniter)

      for name <-
            ~w(create_departments add_member_manager create_department_roles create_department_memberships
           add_department_granted_roles) do
        assert Enum.any?(names, &String.ends_with?(&1, "_departments_#{name}.exs")), name
      end

      path =
        "priv/repo/migrations/" <> Enum.find(names, &(&1 =~ "_departments_create_departments"))

      assert igniter.rewrite |> Rewrite.source!(path) |> Rewrite.Source.get(:content) =~
               "defmodule Test.Repo.Migrations.DepartmentsCreateDepartments"

      {"dwarpal.gen.ui", args} = Enum.find(igniter.tasks, &(elem(&1, 0) == "dwarpal.gen.ui"))
      assert "--departments" in args
    end

    test "--no-departments leaves them out", %{project: project} do
      igniter = install(project, ["--no-departments"])
      refute Enum.any?(migration_names(igniter), &(&1 =~ "_departments_"))
    end

    test "are not added without shared workspaces", %{project: project} do
      for mode <- ~w(none personal) do
        igniter = install(project, ["--tenancy", mode, "--departments"])
        refute Enum.any?(migration_names(igniter), &(&1 =~ "_departments_")), mode
      end
    end

    test "--no-ui does not add them either", %{project: project} do
      igniter = install(project, ["--no-ui", "--departments"])
      refute Enum.any?(migration_names(igniter), &(&1 =~ "_departments_"))
    end

    test "running again changes nothing that is in place", %{project: project} do
      applied = project |> install(["--departments"]) |> apply_igniter!()
      again = install(applied, ["--departments"])

      assert_unchanged(again, ["config/config.exs", "lib/test_web/router.ex"])
    end
  end

  test "adds Igniter to the dev dependencies when it is missing", %{project: project} do
    igniter = install(project)
    diff = diff(igniter, only: "mix.exs")
    assert diff =~ "igniter"
    assert diff =~ "only: [:dev]"
  end

  test "--no-ui leaves the screens out", %{project: project} do
    igniter = install(project, ["--no-ui"])
    refute Enum.any?(igniter.tasks, fn {task, _args} -> task == "dwarpal.gen.ui" end)
  end

  test "says what to do next", %{project: project} do
    igniter = install(project)
    assert_has_notice(igniter, &(&1 =~ "mix ecto.migrate"))
  end

  defp router_source(igniter) do
    igniter.rewrite |> Rewrite.source!("lib/test_web/router.ex") |> Rewrite.Source.get(:content)
  end

  test "--no-ui does not import a DwarpalRouter that does not exist yet", %{project: project} do
    igniter = install(project, ["--no-ui"])
    router = router_source(igniter)

    assert router =~ "import Dwarpal.Auth"
    refute router =~ "DwarpalRouter"
    refute router =~ "dwarpal_routes"
    assert_has_notice(igniter, &(&1 =~ "serve the package's screens"))
  end

  test "--no-locale-plug leaves the app's own locale handling alone", %{project: project} do
    router = project |> install(["--no-locale-plug"]) |> router_source()

    assert router =~ ~r/plug[ (]:?fetch_current_scope_for_user/
    refute router =~ "Dwarpal.Locale"
  end

  test "the closing notice asks for a row-level-security role only when there are workspaces",
       %{project: project} do
    assert_has_notice(install(project), &(&1 =~ "rls: [enabled: true]"))

    assert_has_notice(
      install(project, ["--tenancy", "personal"]),
      &(&1 =~ "rls: [enabled: true]")
    )

    igniter = install(project, ["--tenancy", "none"])
    assert_has_notice(igniter, &(&1 =~ "no row-level security"))
    refute Enum.any?(igniter.notices, &(&1 =~ "rls: [enabled: true]"))
  end

  test "keeps a live_session that already has options as it is" do
    project =
      phx_test_project()
      |> Igniter.update_file("lib/test_web/router.ex", fn source ->
        Rewrite.Source.update(source, :content, fn content ->
          String.replace(
            content,
            "scope \"/\", TestWeb do",
            "live_session :current_user, on_mount: [{TestWeb.UserAuth, :mount_current_scope}] do\n    end\n\n  scope \"/\", TestWeb do",
            global: false
          )
        end)
      end)
      |> apply_igniter!()

    router = project |> install() |> router_source()

    assert router =~
             "live_session :current_user, on_mount: [{TestWeb.UserAuth, :mount_current_scope}] do"
  end

  describe "changing the mode later" do
    defp migrations(igniter) do
      igniter.rewrite
      |> Rewrite.sources()
      |> Enum.map(& &1.path)
      |> Enum.filter(&String.contains?(&1, "priv/repo/migrations/"))
      |> Enum.sort()
    end

    defp router(igniter) do
      igniter.rewrite |> Rewrite.source!("lib/test_web/router.ex") |> Rewrite.Source.get(:content)
    end

    test "from none to workspaces adds the rest and changes the routes call", %{project: project} do
      none = project |> install(["--tenancy", "none"]) |> apply_igniter!()
      assert router(none) =~ "dwarpal_routes(:none)"
      refute router(none) =~ "Dwarpal.Workspaces.Plugs"

      upgraded = install(none, ["--tenancy", "workspaces"])

      # The identity migrations are already there; only the six others are new.
      added = migrations(upgraded) -- migrations(none)

      assert length(added) ==
               length(Dwarpal.Migrations.files(:workspaces)) -
                 length(Dwarpal.Migrations.files(:none))

      assert Enum.any?(added, &String.ends_with?(&1, "_dwarpal_v1_create_workspaces.exs"))
      refute Enum.any?(added, &String.ends_with?(&1, "_dwarpal_v1_create_accounts.exs"))

      assert router(upgraded) =~ "dwarpal_routes()"
      refute router(upgraded) =~ "dwarpal_routes(:none)"
      assert router(upgraded) =~ "import Dwarpal.Workspaces.Plugs"
      assert diff(upgraded, only: "config/config.exs") =~ "tenancy: :workspaces"

      # The new migrations sort after the old ones.
      assert Enum.min(Enum.map(added, &(&1 |> Path.basename() |> String.slice(0, 14)))) >
               Enum.max(
                 Enum.map(migrations(none), &(&1 |> Path.basename() |> String.slice(0, 14)))
               )
    end

    test "from none to personal calls the personal routes", %{project: project} do
      none = project |> install(["--tenancy", "none"]) |> apply_igniter!()
      upgraded = install(none, ["--tenancy", "personal"])

      assert router(upgraded) =~ "dwarpal_routes(:personal)"
      refute router(upgraded) =~ "dwarpal_routes(:none)"
      assert router(upgraded) =~ "import Dwarpal.Workspaces.Plugs"
    end

    test "running the upgrade twice changes nothing more", %{project: project} do
      applied =
        project
        |> install(["--tenancy", "none"])
        |> apply_igniter!()
        |> install(["--tenancy", "workspaces"])
        |> apply_igniter!()

      again = install(applied, ["--tenancy", "workspaces"])
      assert_unchanged(again, ["config/config.exs", "lib/test_web/router.ex"])
      assert migrations(again) == migrations(applied)
    end
  end

  test "changes nothing when run again", %{project: project} do
    applied = project |> install() |> apply_igniter!()
    again = install(applied)

    assert_unchanged(again, ["config/config.exs", "lib/test_web/router.ex"])

    migrations = fn igniter ->
      igniter.rewrite
      |> Rewrite.sources()
      |> Enum.map(& &1.path)
      |> Enum.filter(&String.contains?(&1, "_dwarpal_"))
      |> Enum.sort()
    end

    # Nothing new is written beside what the first run already put on disk.
    assert migrations.(again) == migrations.(applied)
  end

  test "warns instead of failing when there is no router" do
    igniter = test_project() |> install(["--no-ui"])
    assert_has_warning(igniter, &(&1 =~ "No Phoenix router found"))
  end

  describe "assets/css/app.css" do
    @phoenix_css File.read!("test/fixtures/phoenix_1_8_app.css")

    test "drops the daisyUI plugin and imports the theme after Tailwind" do
      css = Mix.Tasks.Dwarpal.Install.patch_css(@phoenix_css)

      refute css =~ "daisyui"
      assert css =~ ~s|@import "tailwindcss" source(none);\n@import "./theme.css";\n|

      # What Phoenix needs besides daisyUI stays.
      assert css =~ ~s(@plugin "../vendor/heroicons";)
      assert css =~ "@custom-variant phx-click-loading"
      assert css =~ "@custom-variant dark"
    end

    test "the installer patches the project's file, and not with --no-ui", %{project: project} do
      css = fn igniter ->
        igniter.rewrite |> Rewrite.source!("assets/css/app.css") |> Rewrite.Source.get(:content)
      end

      assert css.(install(project)) =~ ~s|@import "./theme.css";|
      refute css.(install(project, ["--no-ui"])) =~ "theme.css"
    end

    test "changes nothing once the theme is imported" do
      once = Mix.Tasks.Dwarpal.Install.patch_css(@phoenix_css)
      assert Mix.Tasks.Dwarpal.Install.patch_css(once) == once
    end
  end

  describe "the app layout" do
    @phoenix_layouts File.read!("test/fixtures/phoenix_1_8_layouts.txt")
    @banner "<Dwarpal.Components.impersonation_banner current_scope={@current_scope} />"

    test "gets the impersonation banner as the first thing in app/1" do
      out = Mix.Tasks.Dwarpal.Install.add_banner(@phoenix_layouts)

      assert out =~ ~s|~H"""\n    #{@banner}\n    <header|
      # flash_group's template is not touched
      assert length(String.split(out, "impersonation_banner")) == 2
    end

    test "changes nothing once the banner is there" do
      once = Mix.Tasks.Dwarpal.Install.add_banner(@phoenix_layouts)
      assert Mix.Tasks.Dwarpal.Install.add_banner(once) == once
    end
  end

  describe "home page" do
    @home "lib/test_web/controllers/page_html/home.html.heex"
    @phoenix_home ~S"""
    <Layouts.app flash={@flash}>
      <p>Peace of mind from prototype to production</p>
    </Layouts.app>
    """

    # The test project has Phoenix's own home page; swap it for `content`, or
    # take it away with `nil`.
    defp with_home(project, nil), do: Igniter.rm(project, @home)

    defp with_home(project, content),
      do: Igniter.create_new_file(project, @home, content, on_exists: :overwrite)

    defp home_content(igniter) do
      igniter.rewrite |> Rewrite.source!(@home) |> Rewrite.Source.get(:content)
    end

    test "an app with no home page template gets the introduction", %{project: project} do
      out = project |> with_home(nil) |> install() |> home_content()

      assert out =~ ~s|gettext("Welcome to %{name}", name: "Test")|
      refute out =~ "HostApp"
    end

    test "Phoenix's default page is replaced when asked, and kept when not", %{project: project} do
      base = project
      stock = home_content(project)
      assert Mix.Tasks.Dwarpal.Install.default_home?(stock)

      assert base |> install(["--home"]) |> home_content() =~ "Welcome to %{name}"
      assert base |> install(["--no-home"]) |> home_content() == stock
      # With no terminal to ask at, nothing is replaced.
      assert base |> install() |> home_content() == stock
    end

    test "a home page the app wrote is never touched", %{project: project} do
      mine = "<h1>My own home</h1>\n"
      assert project |> with_home(mine) |> install(["--home"]) |> home_content() == mine
    end

    test "--no-ui leaves the home page alone", %{project: project} do
      refute project |> with_home(nil) |> install(["--no-ui"]) |> Igniter.exists?(@home)
    end

    test "default_home?/1 recognises Phoenix's own page, and only that" do
      assert Mix.Tasks.Dwarpal.Install.default_home?(@phoenix_home)
      refute Mix.Tasks.Dwarpal.Install.default_home?("<h1>My own home</h1>")
    end
  end

  describe "application layout" do
    defp layout_task?(igniter),
      do: Enum.any?(igniter.tasks, &(elem(&1, 0) == "dwarpal.gen.layout"))

    test "with copied screens, is replaced only when asked", %{project: project} do
      assert project |> install(["--copy-ui", "--layout"]) |> layout_task?()
      refute project |> install(["--copy-ui", "--no-layout"]) |> layout_task?()
      # No terminal to ask at: nothing is replaced.
      refute project |> install(["--copy-ui"]) |> layout_task?()
      refute project |> install(["--copy-ui", "--no-ui", "--layout"]) |> layout_task?()
    end

    test "is not copied for the package's screens, which say how to use it", %{project: project} do
      igniter = install(project, ["--layout"])

      refute layout_task?(igniter)
      assert_has_notice(igniter, &(&1 =~ "Dwarpal.Web.Frame.app"))
    end
  end

  describe "error pages" do
    defp config(igniter),
      do: igniter.rewrite |> Rewrite.source!("config/config.exs") |> Rewrite.Source.get(:content)

    test "a new app gets Dwarpal's", %{project: project} do
      assert config(install(project)) =~ "html: Dwarpal.Web.ErrorHTML"
    end

    test "an app that is set up keeps its own, and so does --no-ui", %{project: project} do
      existing =
        Igniter.Project.Config.configure(project, "config.exs", :dwarpal, [:repo], Test.Repo)

      refute config(install(existing)) =~ "Dwarpal.Web.ErrorHTML"
      refute config(install(project, ["--no-ui"])) =~ "Dwarpal.Web.ErrorHTML"
    end
  end

  describe "the package's screens" do
    defp content(igniter, path),
      do: igniter.rewrite |> Rewrite.source!(path) |> Rewrite.Source.get(:content)

    test "are served without copying any", %{project: project} do
      igniter = install(project)

      assert_has_task(igniter, "dwarpal.gen.ui", [
        "--only",
        "assets",
        "--app",
        "Test",
        "--web",
        "TestWeb",
        "--tenancy",
        "workspaces"
      ])

      assert content(igniter, "config/config.exs") =~ "gettext: TestWeb.Gettext"
      refute content(igniter, "lib/test_web.ex") =~ "Dwarpal.Components"
      assert_has_notice(igniter, &(&1 =~ "mix dwarpal.eject"))
    end

    test "are wired into the app's assets and root layout", %{project: project} do
      igniter = install(project)

      assert content(igniter, "assets/css/app.css") =~
               ~s|@source "../../deps/dwarpal/lib/dwarpal/web";|

      js = content(igniter, "assets/js/app.js")
      assert js =~ ~s|import {hooks as dwarpalHooks} from "phoenix-colocated/dwarpal"|
      assert js =~ "...colocatedHooks, ...dwarpalHooks}"
      assert Mix.Tasks.Dwarpal.Install.add_hooks(js) == js

      root = content(igniter, "lib/test_web/components/layouts/root.html.heex")
      assert root =~ "dwarpal:sidebar"
      assert Mix.Tasks.Dwarpal.Install.add_sidebar_script(root) == root
    end

    test "turn departments on in the config, with their migrations", %{project: project} do
      igniter = install(project, ["--departments"])

      assert content(igniter, "config/config.exs") =~ "departments: [enabled: true]"
      assert Enum.any?(migration_names(igniter), &(&1 =~ "_departments_create_departments"))
      {"dwarpal.gen.ui", args} = Enum.find(igniter.tasks, &(elem(&1, 0) == "dwarpal.gen.ui"))
      refute "--departments" in args
    end

    test "are not forced on an app that has copies", %{project: project} do
      copied =
        Igniter.create_new_file(
          project,
          "lib/test_web/dwarpal_router.ex",
          "defmodule TestWeb.DwarpalRouter do\nend\n"
        )

      igniter = install(copied)

      assert router_source(igniter) =~ "import TestWeb.DwarpalRouter"
      refute content(igniter, "config/config.exs") =~ "gettext: TestWeb.Gettext"
    end

    test "leaves assets alone with copies", %{project: project} do
      igniter = install(project, ["--copy-ui"])

      refute content(igniter, "assets/css/app.css") =~ "dwarpal/lib/dwarpal/web"
    end
  end
end
