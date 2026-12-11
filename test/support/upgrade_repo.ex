defmodule Dwarpal.UpgradeRepo do
  @moduledoc false
  use Ecto.Repo, otp_app: :dwarpal, adapter: Ecto.Adapters.Postgres

  @doc """
  A database that starts identity-only, then gets workspaces. A plain pool, not
  the sandbox: the test runs migrations and commits real changes.
  """
  def test_config do
    Dwarpal.TestRepo.test_config()
    |> Keyword.delete(:pool)
    |> Keyword.put(:pool_size, 5)
    |> Keyword.put(:database, "dwarpal_upgrade_test#{System.get_env("MIX_TEST_PARTITION")}")
  end
end
