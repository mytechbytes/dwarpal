defmodule Mix.Tasks.Dwarpal.Gen.Migrations do
  @shortdoc "Copies Dwarpal's migrations into the host app"

  @moduledoc """
  Copies Dwarpal's database migrations into the host app, so the app owns
  them.

      mix dwarpal.gen.migrations

  Files are written to `priv/repo/migrations` as
  `<timestamp>_dwarpal_<name>.exs`, with the module renamed under the host
  repo (`MyApp.Repo.Migrations.Dwarpal...`). A migration that was already
  copied is skipped, so the task is safe to run again after an upgrade.

  ## Options

    * `--migrations-path` - destination folder (default `priv/repo/migrations`)
    * `--departments` - also copy the departments migrations, for an app that
      keeps the departments source (see `mix dwarpal.gen.departments`).
    * `--tenancy` - `none`, `personal` or `workspaces`. Defaults to `tenancy` in
      your `config :dwarpal`, or `workspaces`. With `none`
      only the identity tables are copied: no workspaces, members,
      invitations, apps or files. Run the task again with another mode later
      to copy the rest. See `Dwarpal.Tenancy`.
  """
  use Mix.Task

  @impl Mix.Task
  def run(args) do
    {opts, _argv} =
      OptionParser.parse!(args,
        strict: [migrations_path: :string, tenancy: :string, departments: :boolean]
      )

    Mix.Task.run("app.config")

    repo = Application.get_env(:dwarpal, :repo) || Mix.raise("config :dwarpal, :repo is not set")
    path = Keyword.get(opts, :migrations_path, "priv/repo/migrations")
    tenancy = tenancy(opts)

    File.mkdir_p!(path)
    base = Dwarpal.Migrations.base_seconds(File.ls!(path))

    plan =
      for(source <- Dwarpal.Migrations.files(tenancy), do: {source, nil}) ++
        if(opts[:departments] && Dwarpal.Tenancy.workspaces?(tenancy),
          do:
            for(
              source <- Dwarpal.Migrations.feature_files(:departments),
              do: {source, :departments}
            ),
          else: []
        )

    created =
      Enum.reduce(plan, 0, fn {source, feature}, count ->
        name =
          if feature,
            do: Dwarpal.Migrations.feature_slug(feature, source),
            else: "dwarpal_" <> Dwarpal.Migrations.slug(source)

        if Enum.any?(File.ls!(path), &String.ends_with?(&1, "_#{name}.exs")) do
          Mix.shell().info("* skipping #{name} (already copied)")
          count
        else
          timestamp = timestamp(base + count)
          destination = Path.join(path, "#{timestamp}_#{name}.exs")

          text =
            if feature,
              do: Dwarpal.Migrations.render_feature(feature, source, repo),
              else: Dwarpal.Migrations.render(source, repo)

          File.write!(destination, text)
          Mix.shell().info("* creating #{destination}")
          count + 1
        end
      end)

    Mix.shell().info("#{created} migration(s) copied. Run `mix ecto.migrate` next.")
  end

  defp tenancy(opts) do
    case opts[:tenancy] do
      nil -> Dwarpal.Tenancy.configured()
      value -> Dwarpal.Tenancy.parse!(value)
    end
  rescue
    error in ArgumentError -> Mix.raise(error.message)
  end

  defp timestamp(seconds) do
    {{y, m, d}, {hh, mm, ss}} = :calendar.gregorian_seconds_to_datetime(seconds)
    :io_lib.format("~4..0B~2..0B~2..0B~2..0B~2..0B~2..0B", [y, m, d, hh, mm, ss]) |> to_string()
  end
end
