defmodule Dwarpal.UITest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Dwarpal.UI
  alias Mix.Tasks.Dwarpal.Gen.Ui, as: GenUi

  @names %{app: :shop, app_module: "Shop", web_module: "ShopWeb"}

  describe "diff/2" do
    test "marks removed and added lines" do
      out = GenUi.diff("a\nb\nc\n", "a\nB\nc\n")
      assert out =~ "- b"
      assert out =~ "+ B"
      assert out =~ "  a"
      assert out =~ "  c"
    end

    test "collapses long runs of unchanged lines around a change" do
      old = Enum.map_join(1..20, "\n", &"line #{&1}")
      new = String.replace(old, "line 10", "CHANGED")
      out = GenUi.diff(old, new)

      assert out =~ "- line 10"
      assert out =~ "+ CHANGED"
      assert out =~ "unchanged lines)"
      refute out =~ "line 1\n"
    end
  end

  describe "templates" do
    test "include every controller the router names" do
      router = File.read!(Path.join(UI.template_root(), "web/dwarpal_router.ex"))
      listed = Enum.map(UI.entries(UI.all_groups()), & &1.template)

      for [_, name] <- Regex.scan(~r/@@WEB_MODULE@@\.(\w+)Controller\b/, router) do
        file = "web/controllers/#{Macro.underscore(name)}_controller.ex"
        assert file in listed, "the copied router names #{name}Controller, which is not copied"
      end
    end

    test "name no module of the package's screens" do
      for entry <- UI.entries(UI.all_groups()), Path.extname(entry.template) == ".ex" do
        text = File.read!(Path.join(UI.template_root(), entry.template))

        refute text =~ ~r/Dwarpal\.Web\.(?!Brand\.style|Translate\b)[A-Z{]/,
               "#{entry.template} leans on a module of the package's screens"
      end
    end

    test "match the files they are made from" do
      for entry <- UI.entries(UI.all_groups()) do
        template = Path.join(UI.template_root(), entry.template)

        assert File.exists?(template),
               "missing template #{entry.template}; run `mix run --no-start scripts/sync_ui.exs`"

        assert File.read!(template) == UI.to_template(entry, File.read!(entry.source)),
               "#{entry.template} is out of date; run `mix run --no-start scripts/sync_ui.exs`"
      end
    end

    test "hold no name of the sample app" do
      for entry <- UI.entries(UI.all_groups()), entry.template != "app/emails.ex" do
        text = File.read!(Path.join(UI.template_root(), entry.template))
        refute text =~ "HostApp", "#{entry.template} still names HostApp"
        refute text =~ "host_app", "#{entry.template} still names host_app"
      end
    end

    test "every screen file is listed, so none is forgotten" do
      listed =
        for %{group: g, source: s} <- UI.entries(UI.all_groups()), g != nil do
          Path.relative_to(s, "examples/host_app/lib/host_app_web")
        end

      # Files that belong to the sample app only.
      sample_only = ~w(
        components/core_components.ex components/layouts.ex components/layouts/root.html.heex
        controllers/error_html.ex controllers/error_json.ex controllers/page_controller.ex
        controllers/personal_controller.ex
        controllers/page_html.ex controllers/page_html/home.html.heex
        live/invoice_live/index.ex live/report_live/index.ex
        endpoint.ex gettext.ex router.ex telemetry.ex
      )

      root = "examples/host_app/lib/host_app_web"

      on_disk =
        root
        |> Path.join("**/*.{ex,heex}")
        |> Path.wildcard()
        |> Enum.map(&Path.relative_to(&1, root))

      assert Enum.sort(on_disk -- (listed ++ sample_only)) == [],
             "files in the sample app that are neither templates nor sample-only"
    end

    test "the workspace screens are left out when there are no workspaces" do
      targets = fn mode -> mode |> then(&UI.entries(UI.groups(), &1)) |> Enum.map(& &1.target) end

      all = targets.(:workspaces)
      assert "lib/@@WEB_PATH@@/live/workspace_live/members.ex" in all
      assert "lib/@@WEB_PATH@@/controllers/invitation_controller.ex" in all

      # A personal workspace has no members to manage, so it has no screens.
      for mode <- [:personal, :none] do
        screens = targets.(mode)
        assert "lib/@@WEB_PATH@@/live/user_live/login.ex" in screens
        assert "lib/@@WEB_PATH@@/dwarpal_router.ex" in screens
        assert "lib/@@APP@@/emails.ex" in screens
        refute Enum.any?(screens, &String.contains?(&1, "workspace_live"))
        refute Enum.any?(screens, &String.contains?(&1, "invitation"))
      end

      assert targets.(:personal) == targets.(:none)
    end

    test "to_template and render turn names both ways" do
      entry = %{template: "web/x.ex"}

      text =
        "defmodule HostAppWeb.A do\n  alias HostApp.B\n  # lib/host_app_web/a.ex, :host_app\nend\n"

      template = UI.to_template(entry, text)

      assert template =~ "@@WEB_MODULE@@.A"

      assert UI.render(template, %{
               app: :host_app,
               app_module: "HostApp",
               web_module: "HostAppWeb"
             }) == text

      assert UI.render(template, @names) =~ "defmodule ShopWeb.A"
      assert UI.render(template, @names) =~ "alias Shop.B"
      assert UI.render(template, @names) =~ "lib/shop_web/a.ex, :shop"
    end
  end

  describe "strip/2" do
    @marked """
    keep
    # @@IF departments@@
    on only
    # @@ELSE departments@@
    # ~ off only
    # @@END departments@@
    end
    """

    test "keeps the feature's parts and drops its alternative when it is on" do
      assert UI.strip(@marked, [:departments]) == "keep\non only\nend\n"
    end

    test "drops the feature's parts and uncomments the alternative when it is off" do
      assert UI.strip(@marked, []) == "keep\noff only\nend\n"
    end

    test "a part with no alternative just goes when the feature is off" do
      text = "a\n<%!-- @@IF departments@@ --%>\nb\n<%!-- @@END departments@@ --%>\nc"
      assert UI.strip(text, []) == "a\nc"
      assert UI.strip(text, [:departments]) == "a\nb\nc"
    end

    test "text with no marker is returned as it is" do
      assert UI.strip("plain\n", []) == "plain\n"
    end
  end

  describe "mix dwarpal.gen.ui" do
    setup do
      dir = Path.join(System.tmp_dir!(), "dwarpal_ui_#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      %{dir: dir}
    end

    defp run_in(dir, args, input \\ "") do
      capture_io(input, fn ->
        File.cd!(dir, fn ->
          Mix.shell(Mix.Shell.IO)
          GenUi.run(args)
        end)
      end)
    end

    test "writes every file with your names", %{dir: dir} do
      output = run_in(dir, ["--app", "Shop", "--web", "ShopWeb"])

      assert File.exists?(Path.join(dir, "lib/shop_web/live/user_live/login.ex"))
      assert File.exists?(Path.join(dir, "lib/shop_web/dwarpal_router.ex"))
      assert File.exists?(Path.join(dir, "lib/shop/emails.ex"))
      assert File.exists?(Path.join(dir, "priv/gettext/hi/LC_MESSAGES/default.po"))
      assert output =~ "file(s) written"
      assert output =~ "import ShopWeb.DwarpalRouter"

      login = File.read!(Path.join(dir, "lib/shop_web/live/user_live/login.ex"))
      assert login =~ "defmodule ShopWeb.UserLive.Login"
      assert login =~ "ShopWeb.AuthComponents.provider_buttons"
    end

    test "leaves no placeholder and no sample name, and every file parses", %{dir: dir} do
      run_in(dir, ["--app", "Shop", "--web", "ShopWeb"])

      # A font is copied as it is; its bytes may hold anything.
      files =
        for file <- Path.wildcard(Path.join(dir, "**/*")),
            File.regular?(file),
            Path.extname(file) not in ~w(.woff2 .webp),
            do: file

      for file <- files do
        text = File.read!(file)
        refute text =~ "@@", "placeholder left in #{file}"

        unless file =~ "emails" do
          refute text =~ "HostApp", "sample name in #{file}"
          refute text =~ "host_app", "sample name in #{file}"
        end

        if String.ends_with?(file, ".ex"), do: Code.string_to_quoted!(text, file: file)
      end

      font = Path.join(dir, "priv/static/fonts/InterVariable.woff2")

      assert File.read!(font) ==
               File.read!("examples/host_app/priv/static/fonts/InterVariable.woff2")
    end

    test "a plain run copies neither the layout nor the home page", %{dir: dir} do
      run_in(dir, ["--app", "Shop", "--web", "ShopWeb"])

      refute File.exists?(Path.join(dir, "lib/shop_web/components/layouts.ex"))
      refute File.exists?(Path.join(dir, "lib/shop_web/controllers/page_html/home.html.heex"))
    end

    test "the layout and the home page are copied when named", %{dir: dir} do
      run_in(dir, ["--app", "Shop", "--web", "ShopWeb", "--only", "layout,home"])

      layouts = File.read!(Path.join(dir, "lib/shop_web/components/layouts.ex"))
      assert layouts =~ "defmodule ShopWeb.Layouts"
      assert layouts =~ "def app(assigns)"

      assert File.read!(Path.join(dir, "lib/shop_web/components/app_shell.ex")) =~
               "impersonation_banner"

      assert File.exists?(Path.join(dir, "lib/shop_web/components/layouts/root.html.heex"))

      home = File.read!(Path.join(dir, "lib/shop_web/controllers/page_html/home.html.heex"))
      assert home =~ ~s|name: "Shop"|
    end

    test "mix dwarpal.gen.layout is the layout group, and asks before replacing", %{dir: dir} do
      args = ["--app", "Shop", "--web", "ShopWeb"]
      capture_io(fn -> File.cd!(dir, fn -> Mix.Tasks.Dwarpal.Gen.Layout.run(args) end) end)

      layouts = Path.join(dir, "lib/shop_web/components/layouts.ex")
      assert File.exists?(layouts)

      File.write!(layouts, "# mine\n")
      output = run_in(dir, ["--only", "layout" | args], "n\n")
      assert output =~ "differs from the current template"
      assert File.read!(layouts) == "# mine\n"
    end

    test "the logo is copied once and never put back over your own", %{dir: dir} do
      args = ["--app", "Shop", "--web", "ShopWeb", "--only", "components"]
      run_in(dir, args)
      logo = Path.join(dir, "priv/static/images/logo.webp")
      assert File.read!(logo) == File.read!("examples/host_app/priv/static/images/logo.webp")

      File.write!(logo, "my own logo")
      output = run_in(dir, args)
      assert File.read!(logo) == "my own logo"
      refute output =~ "differs from the current template"
    end

    test "a plain run copies no departments code: the screens use the package's", %{dir: dir} do
      run_in(dir, ["--app", "Shop", "--web", "ShopWeb"])

      refute File.exists?(Path.join(dir, "lib/shop/departments.ex"))
      assert File.exists?(Path.join(dir, "lib/shop_web/live/workspace_live/departments.ex"))

      members = File.read!(Path.join(dir, "lib/shop_web/live/workspace_live/members.ex"))
      assert members =~ "alias Dwarpal.Departments"
      refute members =~ "Shop.Departments"
    end

    test "--departments copies the source, the screens and the tests", %{dir: dir} do
      output = run_in(dir, ["--app", "Shop", "--web", "ShopWeb", "--departments"])

      for file <-
            ~w(lib/shop/departments.ex lib/shop/departments/roles.ex lib/shop/departments/members.ex
               lib/shop/departments/reporting.ex lib/shop/departments/person.ex
               lib/shop/departments/profile.ex
               lib/shop_web/live/workspace_live/departments.ex
               lib/shop_web/live/workspace_live/department_form.ex
               lib/shop_web/live/workspace_live/department_show.ex
               test/shop/departments/departments_test.exs test/shop/departments/tables_test.exs) do
        assert File.exists?(Path.join(dir, file)), "missing #{file}"
      end

      context = File.read!(Path.join(dir, "lib/shop/departments.ex"))
      assert context =~ "defmodule Shop.Departments do"
      assert context =~ "Shop.Repo"
      refute context =~ "Dwarpal.Departments"

      members = File.read!(Path.join(dir, "lib/shop_web/live/workspace_live/members.ex"))
      assert members =~ "alias Shop.Departments.Reporting"
      assert members =~ "Change manager"
      refute members =~ "@@"

      settings = File.read!(Path.join(dir, "lib/shop_web/live/user_live/settings.ex"))
      assert settings =~ "Shop.Departments.Profile.for_user"
      assert settings =~ "Your reporting line"
      refute settings =~ "@@"

      router = File.read!(Path.join(dir, "lib/shop_web/dwarpal_router.ex"))

      assert router =~
               ~s|live("/departments", unquote(screen.(WorkspaceLive.Departments)), :index)|

      assert output =~ "file(s) written"

      for file <- Path.wildcard(Path.join(dir, "{lib,test}/**/*.{ex,exs}")) do
        text = File.read!(file)
        refute text =~ "@@", "placeholder left in #{file}"
        refute text =~ "HostApp", "sample name in #{file}"
        Code.string_to_quoted!(text, file: file)
      end
    end

    test "--departments needs workspaces", %{dir: dir} do
      run_in(dir, ["--app", "Shop", "--web", "ShopWeb", "--tenancy", "none", "--departments"])
      refute File.exists?(Path.join(dir, "lib/shop/departments.ex"))
    end

    test "a re-run never replaces a department file you changed", %{dir: dir} do
      args = ["--app", "Shop", "--web", "ShopWeb", "--departments"]
      run_in(dir, args)
      context = Path.join(dir, "lib/shop/departments.ex")
      File.write!(context, "# mine\n")

      output = run_in(dir, args)

      assert File.read!(context) == "# mine\n"
      assert output =~ "0 file(s) written."
      assert output =~ "changed file(s) left alone"
    end

    test "a re-run only creates what is missing", %{dir: dir} do
      args = ["--app", "Shop", "--web", "ShopWeb", "--departments"]
      run_in(dir, args)
      File.rm!(Path.join(dir, "lib/shop/departments/roles.ex"))

      output = run_in(dir, args)

      assert File.exists?(Path.join(dir, "lib/shop/departments/roles.ex"))
      assert output =~ "1 file(s) written."
    end

    test "once the departments are in the app, a plain run keeps their parts of shared files", %{
      dir: dir
    } do
      run_in(dir, ["--app", "Shop", "--web", "ShopWeb", "--departments"])
      members = Path.join(dir, "lib/shop_web/live/workspace_live/members.ex")
      before = File.read!(members)

      output = run_in(dir, ["--app", "Shop", "--web", "ShopWeb"])

      assert File.read!(members) == before
      assert output =~ "0 file(s) written."
      refute output =~ "differs from the current template"
    end

    test "turning departments on later asks before touching the members list", %{dir: dir} do
      run_in(dir, ["--app", "Shop", "--web", "ShopWeb"])
      members = Path.join(dir, "lib/shop_web/live/workspace_live/members.ex")
      before = File.read!(members)

      output = run_in(dir, ["--app", "Shop", "--web", "ShopWeb", "--departments"])

      assert File.read!(members) == before
      assert output =~ "members.ex differs from the current template"
      assert File.exists?(Path.join(dir, "lib/shop/departments.ex"))
    end

    test "a re-run leaves unchanged files alone and says so", %{dir: dir} do
      args = ["--app", "Shop", "--web", "ShopWeb", "--only", "screens"]
      run_in(dir, args)

      output = run_in(dir, args)
      assert output =~ "0 file(s) written."
      assert output =~ "file(s) unchanged."
      refute output =~ "differs from the current template"
    end

    test "a changed file is shown as a diff and kept when you decline", %{dir: dir} do
      args = ["--app", "Shop", "--web", "ShopWeb", "--only", "screens"]
      run_in(dir, args)
      login = Path.join(dir, "lib/shop_web/live/user_live/login.ex")
      File.write!(login, "# mine\n")

      output = run_in(dir, args, "n\n")

      assert File.read!(login) == "# mine\n"
      assert output =~ "login.ex differs from the current template"
      assert output =~ "- # mine"
      assert output =~ "+ defmodule ShopWeb.UserLive.Login"
      assert output =~ "changed file(s) left alone"
      assert output =~ "skipped"
    end

    test "answering yes at the prompt overwrites the file", %{dir: dir} do
      args = ["--app", "Shop", "--web", "ShopWeb", "--only", "screens"]
      run_in(dir, args)
      login = Path.join(dir, "lib/shop_web/live/user_live/login.ex")
      File.write!(login, "# mine\n")

      output = run_in(dir, args, "y\n")

      assert File.read!(login) =~ "defmodule ShopWeb.UserLive.Login"
      assert output =~ "overwritten lib/shop_web/live/user_live/login.ex"
    end

    test "--force overwrites a changed file without asking", %{dir: dir} do
      args = ["--app", "Shop", "--web", "ShopWeb", "--only", "screens"]
      run_in(dir, args)
      login = Path.join(dir, "lib/shop_web/live/user_live/login.ex")
      File.write!(login, "# mine\n")

      output = run_in(dir, args ++ ["--force"])

      assert File.read!(login) =~ "defmodule ShopWeb.UserLive.Login"
      assert output =~ "overwritten lib/shop_web/live/user_live/login.ex"
      refute output =~ "differs from the current template"
    end

    test "--tenancy none leaves out the workspace screens and says how to call the routes", %{
      dir: dir
    } do
      output = run_in(dir, ["--app", "Shop", "--web", "ShopWeb", "--tenancy", "none"])

      assert File.exists?(Path.join(dir, "lib/shop_web/live/user_live/login.ex"))
      assert File.exists?(Path.join(dir, "lib/shop_web/live/user_live/settings.ex"))
      refute File.exists?(Path.join(dir, "lib/shop_web/live/workspace_live"))
      refute File.exists?(Path.join(dir, "lib/shop_web/controllers/invitation_controller.ex"))
      assert output =~ "dwarpal_routes(:none)"
    end

    test "--tenancy none leaves nothing that points at a workspace screen", %{dir: dir} do
      run_in(dir, ["--app", "Shop", "--web", "ShopWeb", "--tenancy", "none"])

      # The router macro leaves them out, so a link to one would be dead.
      gone =
        ~r/WorkspaceLive|InvitationController|InvitationHTML|~p"\/(workspaces|w\/|invitations)/

      for file <- Path.wildcard(Path.join(dir, "lib/**/*.ex")) do
        text = File.read!(file)

        code =
          text
          |> String.split("\n")
          |> Enum.reject(&String.match?(&1, ~r/^\s*#/))
          |> Enum.join("\n")

        # `dwarpal_router.ex` names them inside the branch that is skipped.
        unless String.ends_with?(file, "dwarpal_router.ex") do
          refute code =~ gone, "#{file} refers to a workspace screen"
        end

        Code.string_to_quoted!(text, file: file)
      end
    end

    test "the templates use no daisyUI class names" do
      daisy =
        ~r/\b(btn(-[a-z]+)?|badge-[a-z]+|alert-[a-z]+|bg-base-\d+|text-base-content|border-base-\d+|rounded-box|text-error|modal-box)\b/

      for path <- Path.wildcard(Path.join(Dwarpal.UI.template_root(), "web/**/*.{ex,heex}")) do
        refute File.read!(path) =~ daisy, "#{path} still uses a daisyUI class"
      end
    end

    test "--tenancy rejects an unknown mode", %{dir: dir} do
      assert_raise Mix.Error, ~r/unknown tenancy "teams"/, fn ->
        run_in(dir, ["--tenancy", "teams"])
      end
    end

    test "--only limits what is copied", %{dir: dir} do
      run_in(dir, ["--app", "Shop", "--web", "ShopWeb", "--only", "components,gettext"])

      assert File.exists?(Path.join(dir, "lib/shop_web/components/ui_components.ex"))
      assert File.exists?(Path.join(dir, "priv/gettext/default.pot"))
      refute File.exists?(Path.join(dir, "lib/shop_web/live"))
      refute File.exists?(Path.join(dir, "lib/shop"))
    end

    test "--only rejects an unknown group", %{dir: dir} do
      assert_raise Mix.Error, ~r/Unknown group "pages"/, fn ->
        run_in(dir, ["--only", "pages"])
      end
    end

    test "names come from the Mix project by default" do
      names = GenUi.names([])
      assert names.app_module == "Dwarpal"
      assert names.web_module == "DwarpalWeb"
      assert GenUi.names(app: "Acme").web_module == "AcmeWeb"
    end

    test "the generated emails module renders in both languages", %{dir: dir} do
      run_in(dir, ["--app", "Shop", "--web", "ShopWeb", "--only", "emails"])

      # Stands in for the backend of the host's own Gettext module.
      Code.compile_string("""
      defmodule ShopWeb.Gettext do
        use Gettext.Backend, otp_app: :dwarpal
      end
      """)

      [{module, _}] = Code.compile_file(Path.join(dir, "lib/shop/emails.ex"))
      assert module == Shop.Emails

      {subject, text} =
        module.render(:reset_password, %{locale: "en-IN", name: "Asha", url: "https://x.test"})

      assert subject == "Reset your password"
      assert text =~ "https://x.test"

      {subject, _text} =
        module.render(:reset_password, %{locale: "hi-IN", name: "Asha", url: "https://x.test"})

      assert subject =~ ~r/\p{Devanagari}/u
    end
  end
end
