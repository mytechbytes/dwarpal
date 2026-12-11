defmodule Dwarpal.IdentityOnlyRepo do
  @moduledoc false
  use Ecto.Repo, otp_app: :dwarpal, adapter: Ecto.Adapters.Postgres

  @doc """
  Connection options for a database that holds only the identity migrations
  (`Dwarpal.Tenancy` `:none`), to prove nothing in them needs a workspace table.
  """
  def test_config do
    Keyword.put(
      Dwarpal.TestRepo.test_config(),
      :database,
      "dwarpal_identity_only_test#{System.get_env("MIX_TEST_PARTITION")}"
    )
  end
end
