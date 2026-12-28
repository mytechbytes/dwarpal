alias Dwarpal.TestRepo

config = TestRepo.test_config()

case Ecto.Adapters.Postgres.storage_up(config) do
  :ok -> :ok
  {:error, :already_up} -> :ok
  {:error, reason} -> raise "could not create the test database: #{inspect(reason)}"
end

{:ok, _} = TestRepo.start_link(config)

# Run the shipped migrations (the ones `mix dwarpal.gen.migrations` copies).
migrations =
  (Dwarpal.Migrations.files() ++ Dwarpal.Migrations.feature_files(:departments))
  |> Enum.with_index(1)
  |> Enum.map(fn {file, version} ->
    [{module, _}] = Code.require_file(file)
    {version, module}
  end)

# A tenant table of the kind a host app would add, to test isolation on.
migrations = migrations ++ [{1_000, Dwarpal.TestMigrations.CreateInvoices}]

Ecto.Migrator.run(TestRepo, migrations, :up, all: true, log: false)

# A PubSub for the tests that turn on live role updates.
{:ok, _} = Phoenix.PubSub.Supervisor.start_link(name: Dwarpal.TestPubSub)

Dwarpal.TestStorage.init()

Ecto.Adapters.SQL.Sandbox.mode(TestRepo, :manual)

# `mix dwarpal.install` asks its questions at a terminal. No test may depend on
# whether the suite was started from one, so behave as CI does everywhere.
System.put_env("CI", "true")

ExUnit.start()
