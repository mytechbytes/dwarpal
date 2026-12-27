defmodule Mix.Tasks.Dwarpal.Eject do
  @shortdoc "Copies one of Dwarpal's screens into your app to change it"

  @moduledoc """
  Copies one screen from the package into your app and routes to your copy. The
  other screens stay with the package and keep getting its fixes.

      mix dwarpal.eject workspace_members
      mix dwarpal.eject user_login user_registration
      mix dwarpal.eject --list

  A screen's name is its module's, as `dwarpal_routes(screens: [...])` takes
  it: `workspace_members` for `Dwarpal.Web.WorkspaceLive.Members`
  (`workspace.members` works too). A controller, such as `invitation`, brings
  its HTML module and templates.

  The copy is the package's file under your app's name. It still uses the
  package's components and translations, so nothing else has to be copied.
  Updates of Dwarpal do not touch it: compare with the changelog when you
  upgrade.

  ## Options

    * `--list` - show the names.
    * `--web` - your web module, such as `MyAppWeb`.
    * `--force` - replace a copy that is already there.
  """
  use Mix.Task

  @switches [list: :boolean, web: :string, app: :string, force: :boolean]

  @impl Mix.Task
  def run(args) do
    {opts, names} = OptionParser.parse!(args, strict: @switches)

    cond do
      opts[:list] ->
        Enum.each(screens() |> Map.keys() |> Enum.sort(), &Mix.shell().info(&1))

      names == [] ->
        Mix.raise("Name a screen, such as `mix dwarpal.eject workspace_members`, or use --list.")

      true ->
        eject(Enum.map(names, &String.replace(&1, ".", "_")), opts)
    end
  end

  # The screens, by the name the router knows each by.
  defp screens do
    root = source_root()

    for pattern <- ["live/*/*.ex", "controllers/*_controller.ex"],
        path <- Path.wildcard(Path.join(root, pattern)),
        relative = Path.relative_to(path, root),
        into: %{} do
      module = Module.concat([module_name(relative)])
      {Atom.to_string(Dwarpal.Web.Router.screen_name(module)), relative}
    end
  end

  # Where the package keeps them, beside this task.
  defp source_root, do: Path.expand("../../dwarpal/web", __DIR__)

  defp eject(wanted, opts) do
    screens = screens()

    # A controller can be named without its suffix: `invitation`.
    wanted =
      Enum.map(wanted, fn name ->
        if Map.has_key?(screens, name <> "_controller"), do: name <> "_controller", else: name
      end)

    case wanted -- Map.keys(screens) do
      [] -> :ok
      unknown -> Mix.raise("No screen named #{Enum.join(unknown, ", ")}. See --list.")
    end

    names = Mix.Tasks.Dwarpal.Gen.Ui.names(opts)
    web_path = Macro.underscore(names.web_module)

    for name <- wanted do
      relative = Map.fetch!(screens, name)

      for file <- [relative | companions(relative)] do
        target = Path.join(["lib", web_path, file])

        if File.exists?(target) and !opts[:force] do
          Mix.shell().info("* kept #{target}")
        else
          File.mkdir_p!(Path.dirname(target))
          File.write!(target, own(File.read!(Path.join(source_root(), file)), relative, names))
          Mix.shell().info("* created #{target}")
        end
      end

      route(name, relative, names, web_path)
    end

    :ok
  end

  # A controller's HTML module and its templates.
  defp companions("controllers/" <> _ = relative) do
    base = relative |> String.replace_suffix("_controller.ex", "_html")
    root = source_root()

    [base <> ".ex" | Path.wildcard(Path.join(root, base <> "/*"))]
    |> Enum.map(&Path.relative_to(&1, root))
    |> Enum.filter(&File.exists?(Path.join(root, &1)))
  end

  defp companions(_), do: []

  # The package's text under the app's names: the screen's own module (and the
  # HTML module of a controller), and the app's departments when it has a copy.
  defp own(text, relative, names) do
    module = module_name(relative)
    html = String.replace_suffix(module, "Controller", "HTML")

    text =
      Enum.reduce(Enum.uniq([module, html]), text, fn name, text ->
        String.replace(
          text,
          ~r/Dwarpal\.Web\.#{Regex.escape(name)}\b/,
          "#{names.web_module}.#{name}"
        )
      end)

    if File.exists?("lib/#{names.app}/departments.ex"),
      do: String.replace(text, "Dwarpal.Departments", "#{names.app_module}.Departments"),
      else: text
  end

  # `live/workspace_live/members.ex` is `WorkspaceLive.Members`, whose acronyms
  # the file itself spells.
  defp module_name(relative) do
    source = File.read!(Path.join(source_root(), relative))
    [_, name] = Regex.run(~r/defmodule Dwarpal\.Web\.([\w.]+) do/, source)
    name
  end

  defp route(name, relative, names, web_path) do
    module = "#{names.web_module}.#{module_name(relative)}"
    entry = "#{name}: #{module}"
    path = Path.join(["lib", web_path, "router.ex"])

    with true <- File.exists?(path),
         text = File.read!(path),
         false <- String.contains?(text, entry),
         {:ok, new} <- add_screen(text, entry) do
      File.write!(path, new)
      Mix.shell().info("* routed #{name} to #{module} in #{path} (run `mix format`)")
    else
      true -> :ok
      _ -> Mix.shell().info("Add to your router: dwarpal_routes(screens: [#{entry}])")
    end
  end

  @doc false
  # Adds `name: Module` to the router's `dwarpal_routes` call.
  def add_screen(router, entry) do
    cond do
      router =~ ~r/dwarpal_routes\([^)]*screens: \[/ ->
        {:ok, String.replace(router, ~r/(dwarpal_routes\([^)]*screens: \[)/, "\\1#{entry}, ")}

      router =~ ~r/dwarpal_routes\(\s*\)/ ->
        {:ok,
         String.replace(router, ~r/dwarpal_routes\(\s*\)/, "dwarpal_routes(screens: [#{entry}])")}

      router =~ ~r/dwarpal_routes\(:\w+\)/ ->
        {:ok,
         String.replace(
           router,
           ~r/dwarpal_routes\((:\w+)\)/,
           "dwarpal_routes(\\1, screens: [#{entry}])"
         )}

      true ->
        :error
    end
  end
end
