defmodule Dwarpal.TwoFactorGuardTest do
  # async: false - sets the global encryption key.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Auth, TwoFactor}
  alias Dwarpal.Accounts.UserTotp

  setup do
    put_config(encryption_key: Base.encode64(:crypto.strong_rand_bytes(32)))
    user = confirmed_user_fixture()
    %{secret: encoded} = TwoFactor.begin_enrollment(user)
    secret = Base.decode32!(encoded, padding: false)
    {:ok, recovery} = TwoFactor.confirm_enrollment(user, NimbleTOTP.verification_code(secret))
    # As if enrolled long ago, so the current code is unused.
    TestRepo.update_all(UserTotp, set: [last_step: nil])

    %{user: user, secret: secret, recovery: recovery}
  end

  defp code(secret, periods \\ 0),
    do: NimbleTOTP.verification_code(secret, time: System.os_time(:second) + periods * 30)

  defp wrong(user, times),
    do: for(_ <- 1..times, do: assert(TwoFactor.verify(user, "000000x") == :error))

  test "a code works once, and an older one not at all", %{user: user, secret: secret} do
    current = code(secret)
    assert TwoFactor.verify(user, current) == :ok
    assert TwoFactor.verify(user, current) == :error
    assert TwoFactor.verify(user, code(secret, -1)) == :error
    assert TwoFactor.verify(user, code(secret, 1)) == :ok
  end

  test "five wrong codes lock the second factor", %{user: user} = context do
    wrong(user, 5)

    assert TwoFactor.locked?(user)
    assert TwoFactor.verify(user, code(context.secret)) == :error
    assert TwoFactor.verify(user, hd(context.recovery)) == :error
  end

  test "a right code starts the count again", %{user: user, secret: secret} do
    wrong(user, 4)
    assert TwoFactor.verify(user, code(secret)) == :ok
    wrong(user, 4)
    refute TwoFactor.locked?(user)
  end

  test "the lock ends", %{user: user, secret: secret} do
    wrong(user, 5)
    past = DateTime.add(DateTime.utc_now(:second), -1, :second)
    TestRepo.update_all(UserTotp, set: [locked_until: past])

    refute TwoFactor.locked?(user)
    assert TwoFactor.verify(user, code(secret)) == :ok
  end

  test "a locked account's waiting sign-in is dropped", %{user: user} do
    conn =
      :get
      |> Plug.Test.conn("/")
      |> Plug.Test.init_test_session(%{})
      |> Auth.start_two_factor(user)

    assert Auth.pending_two_factor_user(conn)
    wrong(user, 5)
    refute Auth.pending_two_factor_user(conn)
  end

  test "how long a code may be awaited comes from the config" do
    user = Dwarpal.TestHelpers.confirmed_user_fixture()

    conn =
      :get
      |> Plug.Test.conn("/")
      |> Plug.Test.init_test_session(%{})
      |> Auth.start_two_factor(user)

    started = Plug.Conn.get_session(conn, :pending_two_factor)
    earlier = %{started | "at" => started["at"] - 700}
    conn = Plug.Conn.put_session(conn, :pending_two_factor, earlier)

    refute Auth.pending_two_factor_user(conn)

    Dwarpal.ConfigHelpers.put_config(tokens: [two_factor_ttl_seconds: 900])
    assert Auth.pending_two_factor_user(conn)
  end
end
