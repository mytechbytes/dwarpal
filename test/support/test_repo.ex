defmodule Dwarpal.TestRepo do
  @moduledoc false
  use Ecto.Repo, otp_app: :dwarpal, adapter: Ecto.Adapters.Postgres

  @doc "Connection options for the test database, overridable by environment."
  def test_config do
    [
      username: System.get_env("DWARPAL_DB_USER", "postgres"),
      password: System.get_env("DWARPAL_DB_PASSWORD", "postgres"),
      hostname: System.get_env("DWARPAL_DB_HOST", "localhost"),
      port: String.to_integer(System.get_env("DWARPAL_DB_PORT", "5433")),
      database: "dwarpal_test#{System.get_env("MIX_TEST_PARTITION")}",
      pool: Ecto.Adapters.SQL.Sandbox,
      pool_size: System.schedulers_online() * 2
    ]
  end
end
