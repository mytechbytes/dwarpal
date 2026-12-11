defmodule Mix.Tasks.Dwarpal.Gen.Ui do
  @shortdoc "Copies the Dwarpal screens, components, translations and emails into your app"

  @moduledoc """
  Copies the screens (sign in, register, magic link, reset password, verify
  email, workspace picker and settings, members, invitations, roles, apps,
  sessions, profile), their components, English and Hindi translations and the
  email wording into your app. The code is yours afterwards: edit it freely.

      mix dwarpal.gen.ui

  A file that already exists is left alone and listed, so running the task
  again never overwrites your edits.

  ## Options

    * `--only` - what to copy: `screens`, `components`, `gettext`, `emails`.
      Repeat it or separate with commas: `--only screens,components`.
    * `--tenancy` - `none`, `personal` or `workspaces`. Defaults to `tenancy` in
      your `config :dwarpal`, or `workspaces`. With `none`
      the workspace, member, invitation and app screens are left out, and the
      router macro is called as `dwarpal_routes(:none)`; the same for
      `personal`, with `dwarpal_routes(:personal)`. See `Dwarpal.Tenancy`.
    * `--force` - overwrite files that already exist.
    * `--app` - your app's module, such as `MyApp`. Defaults to the Mix project.
    * `--web` - your web module, such as `MyAppWeb`. Defaults to the app plus
      `Web`.

  ## After copying

  Follow the steps it prints: add `dwarpal_routes()` to your router, set
  `email: [templates: MyApp.Emails]` if you copied the emails, and run
  `mix gettext.extract --merge` after you change any text. See
  `Dwarpal.UI` for how the screens are kept in step with the sample app.
  """
  use Mix.Task

  alias Dwarpal.UI

  @switches [only: :keep, force: :boolean, app: :string, web: :string, tenancy: :string]

  @impl Mix.Task
  def run(args) do
    {opts, _argv} = OptionParser.parse!(args, strict: @switches)

    names = names(opts)
    groups = groups(opts)
    tenancy = tenancy(opts)
    force? = Keyword.get(opts, :force, false)

    results =
      for entry <- UI.entries(groups, tenancy) do
        copy(entry, names, force?)
      end

    report(results, names, tenancy)
    :ok
  end

  defp tenancy(opts) do
    case opts[:tenancy] do
      nil -> Dwarpal.Tenancy.configured()
      value -> Dwarpal.Tenancy.parse!(value)
    end
  rescue
    error in ArgumentError -> Mix.raise(error.message)
  end

  @doc false
  def names(opts) do
    app_module = opts[:app] || Mix.Project.config()[:app] |> to_string() |> Macro.camelize()
    web_module = opts[:web] || app_module <> "Web"

    %{app: Macro.underscore(app_module), app_module: app_module, web_module: web_module}
  end

  defp groups(opts) do
    case Keyword.get_values(opts, :only) do
      [] ->
        UI.groups()

      values ->
        values
        |> Enum.flat_map(&String.split(&1, ",", trim: true))
        |> Enum.map(fn value ->
          group = Enum.find(UI.groups(), &(Atom.to_string(&1) == String.trim(value)))

          group ||
            Mix.raise("Unknown group #{inspect(value)}. Use #{Enum.join(UI.groups(), ", ")}.")
        end)
    end
  end

  defp copy(entry, names, force?) do
    target = entry.target |> UI.render(names)
    template = Path.join(UI.template_root(), entry.template)
    text = template |> File.read!() |> UI.render(names)

    cond do
      File.exists?(target) and not force? ->
        {:skipped, target}

      true ->
        existed? = File.exists?(target)
        File.mkdir_p!(Path.dirname(target))
        File.write!(target, text)
        {if(existed?, do: :overwritten, else: :created), target}
    end
  end

  defp report(results, names, tenancy) do
    for {status, target} <- results do
      Mix.shell().info("* #{status} #{target}")
    end

    created = Enum.count(results, &match?({s, _} when s in [:created, :overwritten], &1))
    skipped = for {:skipped, target} <- results, do: target

    Mix.shell().info("\n#{created} file(s) written.")

    if skipped != [] do
      Mix.shell().info(
        "#{length(skipped)} existing file(s) left alone. Use --force to replace them."
      )
    end

    Mix.shell().info("""

    Next:

      1. In #{names.web_module}.Router, after the :browser pipeline:

           import #{names.web_module}.DwarpalRouter
           #{routes_call(tenancy)}

         (`mix dwarpal.install` does this for you.)

      2. If you copied the emails, set in config:

           config :dwarpal, email: [from: {"Name", "no-reply@example.com"}, templates: #{names.app_module}.Emails]

      3. Run `mix gettext.extract --merge` to keep the translations in step.
    """)
  end

  defp routes_call(:none), do: "dwarpal_routes(:none)"
  defp routes_call(:personal), do: "dwarpal_routes(:personal)"
  defp routes_call(_), do: "dwarpal_routes()"
end
