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
      OptionParser.parse!(args, strict: [migrations_path: :string, tenancy: :string])

    Mix.Task.run("app.config")

    repo = Application.get_env(:dwarpal, :repo) || Mix.raise("config :dwarpal, :repo is not set")
    path = Keyword.get(opts, :migrations_path, "priv/repo/migrations")
    tenancy = tenancy(opts)

    File.mkdir_p!(path)
    base = base_seconds(path)

    created =
      Enum.reduce(Dwarpal.Migrations.files(tenancy), 0, fn source, count ->
        name = "dwarpal_" <> Dwarpal.Migrations.slug(source)

        if Enum.any?(File.ls!(path), &String.ends_with?(&1, "_#{name}.exs")) do
          Mix.shell().info("* skipping #{name} (already copied)")
          count
        else
          timestamp = timestamp(base + count)
          destination = Path.join(path, "#{timestamp}_#{name}.exs")
          File.write!(destination, Dwarpal.Migrations.render(source, repo))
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

  # Now, or one second after the newest migration already in the folder, so
  # migrations copied by a later run (for example when workspaces are added)
  # always sort after the ones copied before.
  defp base_seconds(path) do
    now = :calendar.datetime_to_gregorian_seconds(:calendar.universal_time())

    newest =
      for file <- File.ls!(path),
          [stamp] <- [Regex.run(~r/\A\d{14}(?=_)/, file)],
          {:ok, naive} <- [NaiveDateTime.from_iso8601(iso(stamp))],
          do: naive |> NaiveDateTime.to_erl() |> :calendar.datetime_to_gregorian_seconds()

    Enum.max([now | Enum.map(newest, &(&1 + 1))])
  end

  defp iso(<<y::binary-4, m::binary-2, d::binary-2, hh::binary-2, mm::binary-2, ss::binary-2>>),
    do: "#{y}-#{m}-#{d}T#{hh}:#{mm}:#{ss}Z"

  defp timestamp(seconds) do
    {{y, m, d}, {hh, mm, ss}} = :calendar.gregorian_seconds_to_datetime(seconds)
    :io_lib.format("~4..0B~2..0B~2..0B~2..0B~2..0B~2..0B", [y, m, d, hh, mm, ss]) |> to_string()
  end
end
