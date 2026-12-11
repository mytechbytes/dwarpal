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
  """
  use Mix.Task

  @impl Mix.Task
  def run(args) do
    {opts, _argv} = OptionParser.parse!(args, strict: [migrations_path: :string])
    Mix.Task.run("app.config")

    repo = Application.get_env(:dwarpal, :repo) || Mix.raise("config :dwarpal, :repo is not set")
    path = Keyword.get(opts, :migrations_path, "priv/repo/migrations")

    File.mkdir_p!(path)

    created =
      Enum.reduce(Dwarpal.Migrations.files(), 0, fn source, count ->
        name = "dwarpal_" <> Dwarpal.Migrations.slug(source)

        if Enum.any?(File.ls!(path), &String.ends_with?(&1, "_#{name}.exs")) do
          Mix.shell().info("* skipping #{name} (already copied)")
          count
        else
          timestamp = timestamp(count)
          destination = Path.join(path, "#{timestamp}_#{name}.exs")
          File.write!(destination, Dwarpal.Migrations.render(source, repo))
          Mix.shell().info("* creating #{destination}")
          count + 1
        end
      end)

    Mix.shell().info("#{created} migration(s) copied. Run `mix ecto.migrate` next.")
  end

  defp timestamp(offset) do
    {{y, m, d}, {hh, mm, ss}} = :calendar.universal_time()
    base = :calendar.datetime_to_gregorian_seconds({{y, m, d}, {hh, mm, ss}}) + offset
    {{y, m, d}, {hh, mm, ss}} = :calendar.gregorian_seconds_to_datetime(base)
    :io_lib.format("~4..0B~2..0B~2..0B~2..0B~2..0B~2..0B", [y, m, d, hh, mm, ss]) |> to_string()
  end
end
