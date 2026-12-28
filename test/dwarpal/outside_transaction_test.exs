defmodule Dwarpal.OutsideTransactionTest do
  # The sandbox wraps every test in a transaction, which a real request is not
  # in. These run on a plain connection, so they commit and clean up themselves.
  use ExUnit.Case, async: false

  import Dwarpal.ConfigHelpers

  alias Dwarpal.Accounts.User
  alias Dwarpal.{Passkeys, TestRepo}
  alias Ecto.Adapters.SQL.Sandbox

  test "a passkey login token is redeemed once outside a transaction" do
    put_config(passkeys: [enabled: true, rp_id: "localhost", origin: "http://localhost:4000"])

    Sandbox.unboxed_run(TestRepo, fn ->
      user =
        TestRepo.insert!(%User{
          email: "unboxed-#{System.unique_integer([:positive])}@example.com",
          locale: "en-IN",
          time_zone: "Etc/UTC"
        })

      try do
        secret = String.duplicate("k", 64)
        token = Phoenix.Token.sign(secret, "passkey login", user.id)

        assert Passkeys.redeem_login_token(secret, token) == {:ok, user.id}
        assert Passkeys.redeem_login_token(secret, token) == :error
      after
        TestRepo.delete!(user)
      end
    end)
  end
end
