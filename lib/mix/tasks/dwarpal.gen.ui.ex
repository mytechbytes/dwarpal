defmodule Mix.Tasks.Dwarpal.Gen.Ui do
  @shortdoc "Copies the Dwarpal screens, components, translations and emails into your app"

  @moduledoc """
  Copies the screens (sign in, register, magic link, reset password, verify
  email, workspace picker and settings, members, invitations, roles, apps,
  sessions, profile), their components, English and Hindi translations and the
  email wording into your app. The code is yours afterwards: edit it freely.

      mix dwarpal.gen.ui

  The code is yours afterwards, so the task never changes a file behind your
  back. On a re-run, a file you have not touched is reported as unchanged and
  left as-is. A file that now differs from the current template — because you
  edited it, or because a Dwarpal upgrade changed the template — is shown as a
  diff (your copy to the template) and you are asked whether to overwrite it, one
  file at a time. Answer `n` to keep yours. With `--force` it overwrites every
  changed file without asking; where there is no terminal to ask at (CI, a
  script), an unanswered prompt keeps your file.

  ## Options

    * `--only` - what to copy: `screens`, `components`, `assets` (the theme,
      fonts and logos, which `components` includes), `gettext`, `emails`.
      Repeat it or separate with commas: `--only screens,components`. Two more
      groups are copied only when named: `layout` (see `mix dwarpal.gen.layout`)
      and `home` (a short introduction home page, which replaces your home
      template).
    * `--tenancy` - `none`, `personal` or `workspaces`. Defaults to `tenancy` in
      your `config :dwarpal`, or `workspaces`. With `none`
      the workspace, member, invitation and app screens are left out, and the
      router macro is called as `dwarpal_routes(:none)`; the same for
      `personal`, with `dwarpal_routes(:personal)`. See `Dwarpal.Tenancy`.
    * `--departments` - also copy the departments source: the context modules,
      schemas, screens and tests, and keep the department parts of the members
      list, the sidebar and the routes. The same as `--only` naming the
      `departments` group on top of the default ones. Prefer
      `mix dwarpal.gen.departments`, which copies the migrations too.
    * `--force` - overwrite every changed file without showing a diff or asking.
    * `--dry-run` - say what would be created and show how changed files differ
      from the templates, writing nothing.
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

  @switches [
    only: :keep,
    force: :boolean,
    app: :string,
    web: :string,
    tenancy: :string,
    departments: :boolean,
    dry_run: :boolean
  ]

  @impl Mix.Task
  def run(args) do
    {opts, _argv} = OptionParser.parse!(args, strict: @switches)

    names = names(opts)
    tenancy = tenancy(opts)
    groups = groups(opts)
    groups = if opts[:departments], do: Enum.uniq(groups ++ [:departments]), else: groups
    features = features(groups, names)
    force? = Keyword.get(opts, :force, false)
    entries = UI.entries(groups, tenancy)

    if opts[:dry_run] do
      preview(entries, names, features)
    else
      results = for entry <- entries, do: copy(entry, names, features, force?)
      report(results, names, tenancy, :screens in groups)
    end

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
          group = Enum.find(UI.all_groups(), &(Atom.to_string(&1) == String.trim(value)))

          group ||
            Mix.raise("Unknown group #{inspect(value)}. Use #{Enum.join(UI.all_groups(), ", ")}.")
        end)
    end
  end

  # The features whose marked parts of shared files (the members list, the
  # sidebar, the router) are kept: those being copied now, and those whose source
  # is already in the app, so a re-run does not offer to take them out again.
  defp features(groups, names) do
    for feature <- UI.features(),
        feature in groups or File.exists?(feature_marker(feature, names)),
        do: feature
  end

  defp feature_marker(:departments, names), do: "lib/#{names.app}/departments.ex"

  # What a copy would do, one line a file, with the diff of a changed one.
  defp preview(entries, names, features) do
    counts =
      Enum.frequencies_by(entries, fn entry ->
        {target, text} = render(entry, names, features)

        cond do
          not File.exists?(target) ->
            Mix.shell().info("* would create #{target}")
            :create

          Map.get(entry, :keep, false) or File.read!(target) == text ->
            :same

          true ->
            Mix.shell().info("\n#{target} differs from the current template:\n")
            unless UI.binary?(entry), do: Mix.shell().info(diff(File.read!(target), text))
            :differ
        end
      end)

    Mix.shell().info(
      "\nNothing was written. #{Map.get(counts, :create, 0)} to create, " <>
        "#{Map.get(counts, :differ, 0)} changed, #{Map.get(counts, :same, 0)} unchanged."
    )
  end

  defp render(entry, names, features) do
    raw = File.read!(Path.join(UI.template_root(), entry.template))
    text = if UI.binary?(entry), do: raw, else: UI.render(raw, names, features)
    {UI.render(entry.target, names), text}
  end

  defp copy(entry, names, features, force?) do
    {target, text} = render(entry, names, features)

    cond do
      not File.exists?(target) ->
        write(target, text)
        {:created, target}

      Map.get(entry, :keep, false) ->
        # Your own logo, say: never replaced, never asked about.
        {:kept, target}

      File.read!(target) == text ->
        {:unchanged, target}

      force? ->
        write(target, text)
        {:overwritten, target}

      stock_core_components?(target) ->
        # Phoenix's own file, never edited into the new style: replace it, and
        # keep a copy, since the screens need `button_class/2` and friends.
        File.cp!(target, target <> ".orig")
        write(target, text)
        {:overwritten, target}

      true ->
        prompt_overwrite(target, text)
    end
  end

  defp stock_core_components?(target) do
    Path.basename(target) == "core_components.ex" and
      not String.contains?(File.read!(target), "def button_class")
  end

  # The file exists and differs: show the diff and ask. With no terminal to
  # answer at, the prompt defaults to keeping the file.
  defp prompt_overwrite(target, text) do
    Mix.shell().info("\n#{target} differs from the current template:\n")
    Mix.shell().info(diff(File.read!(target), text))

    if Mix.shell().yes?("Overwrite #{target}?", default: :no) do
      write(target, text)
      {:overwritten, target}
    else
      {:skipped, target}
    end
  end

  defp write(target, text) do
    File.mkdir_p!(Path.dirname(target))
    File.write!(target, text)
  end

  defp report(results, names, tenancy, screens?) do
    for {status, target} <- results, status not in [:unchanged, :kept] do
      Mix.shell().info("* #{status} #{target}")
    end

    written = Enum.count(results, &match?({s, _} when s in [:created, :overwritten], &1))
    unchanged = Enum.count(results, &match?({:unchanged, _}, &1))
    skipped = for {:skipped, target} <- results, do: target

    Mix.shell().info("\n#{written} file(s) written.")

    if unchanged > 0 do
      Mix.shell().info("#{unchanged} file(s) unchanged.")
    end

    if skipped != [] do
      Mix.shell().info(
        "#{length(skipped)} changed file(s) left alone. Use --force to replace them."
      )
    end

    if screens?, do: next_steps(names, tenancy)
  end

  defp next_steps(names, tenancy) do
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

  @context 3

  @doc false
  # A unified-style diff from `old` to `new`, dependency-free (uses
  # `List.myers_difference/2`). Long runs of unchanged lines are collapsed so
  # only the changes and a little surrounding context are shown.
  def diff(old, new) do
    old
    |> String.split("\n")
    |> List.myers_difference(String.split(new, "\n"))
    |> to_runs()
    |> render_runs()
    |> Enum.join("\n")
  end

  # Merge adjacent del/ins into one "change" run; keep eq runs on their own.
  defp to_runs(diff) do
    diff
    |> Enum.reduce([], fn
      {:eq, lines}, acc ->
        [{:eq, lines} | acc]

      {op, lines}, [{:change, prev} | rest] when op in [:del, :ins] ->
        [{:change, prev ++ Enum.map(lines, &{op, &1})} | rest]

      {op, lines}, acc when op in [:del, :ins] ->
        [{:change, Enum.map(lines, &{op, &1})} | acc]
    end)
    |> Enum.reverse()
  end

  defp render_runs(runs) do
    last = length(runs) - 1

    runs
    |> Enum.with_index()
    |> Enum.flat_map(fn {run, i} -> render_run(run, i, last) end)
  end

  defp render_run({:change, changes}, _i, _last) do
    Enum.map(changes, fn
      {:del, line} -> "- " <> line
      {:ins, line} -> "+ " <> line
    end)
  end

  defp render_run({:eq, lines}, i, last) do
    cond do
      # Before the first change, keep only the trailing context.
      i == 0 ->
        ellipsis(length(lines) - @context) ++ eq(Enum.take(lines, -@context))

      # After the last change, keep only the leading context.
      i == last ->
        eq(Enum.take(lines, @context)) ++ ellipsis(length(lines) - @context)

      length(lines) <= 2 * @context ->
        eq(lines)

      true ->
        eq(Enum.take(lines, @context)) ++
          ellipsis(length(lines) - 2 * @context) ++ eq(Enum.take(lines, -@context))
    end
  end

  defp eq(lines), do: Enum.map(lines, &("  " <> &1))

  defp ellipsis(n) when n <= 0, do: []
  defp ellipsis(n), do: ["    ... (#{n} unchanged line#{if n == 1, do: "", else: "s"})"]

  defp routes_call(:none), do: "dwarpal_routes(:none)"
  defp routes_call(:personal), do: "dwarpal_routes(:personal)"
  defp routes_call(_), do: "dwarpal_routes()"
end
