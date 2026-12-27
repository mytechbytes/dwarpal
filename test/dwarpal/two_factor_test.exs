defmodule Dwarpal.TwoFactorTest do
  # Not async: sets the global encryption_key and two_factor config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.TwoFactor

  setup do
    put_config(
      encryption_key: Base.encode64(:crypto.strong_rand_bytes(32)),
      two_factor: [issuer: "Test", recovery_codes: 4]
    )

    %{user: confirmed_user_fixture()}
  end

  defp raw(secret_base32), do: Base.decode32!(secret_base32, padding: false)
  defp code_for(secret_base32), do: NimbleTOTP.verification_code(raw(secret_base32))

  # A code works once, so forget the one enrollment used.
  defp forget_used_code,
    do: Dwarpal.TestRepo.update_all(Dwarpal.Accounts.UserTotp, set: [last_step: nil])

  defp wrong_code(secret_base32) do
    valid = code_for(secret_base32)
    if valid == "000000", do: "000001", else: "000000"
  end

  test "enrollment is pending until a code confirms it", %{user: user} do
    refute TwoFactor.enabled_for?(user)

    %{secret: secret, uri: uri} = TwoFactor.begin_enrollment(user)
    assert uri =~ "otpauth://totp/Test"
    assert uri =~ "issuer=Test"
    assert TwoFactor.pending?(user)
    refute TwoFactor.enabled_for?(user)

    assert TwoFactor.confirm_enrollment(user, wrong_code(secret)) == :error
    assert TwoFactor.pending?(user)

    assert {:ok, codes} = TwoFactor.confirm_enrollment(user, code_for(secret))
    assert length(codes) == 4
    assert TwoFactor.enabled_for?(user)
    refute TwoFactor.pending?(user)
  end

  test "verify accepts a current code and rejects a wrong one", %{user: user} do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    {:ok, _} = TwoFactor.confirm_enrollment(user, code_for(secret))
    forget_used_code()

    assert TwoFactor.verify(user, code_for(secret)) == :ok
    assert TwoFactor.verify(user, wrong_code(secret)) == :error
  end

  test "verify accepts a code from the previous window (clock drift)", %{user: user} do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    {:ok, _} = TwoFactor.confirm_enrollment(user, code_for(secret))
    forget_used_code()

    prev = NimbleTOTP.verification_code(raw(secret), time: System.os_time(:second) - 30)
    assert TwoFactor.verify(user, prev) == :ok
  end

  test "recovery codes each work once and ignore case and spacing", %{user: user} do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    {:ok, [c1, c2 | _]} = TwoFactor.confirm_enrollment(user, code_for(secret))

    assert TwoFactor.recovery_codes_remaining(user) == 4
    assert TwoFactor.verify(user, c1) == :ok
    assert TwoFactor.recovery_codes_remaining(user) == 3
    assert TwoFactor.verify(user, c1) == :error

    assert TwoFactor.verify(user, " " <> String.downcase(c2) <> " ") == :ok
    assert TwoFactor.recovery_codes_remaining(user) == 2
  end

  test "regenerating recovery codes replaces the old set", %{user: user} do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    {:ok, old} = TwoFactor.confirm_enrollment(user, code_for(secret))

    assert {:ok, new} = TwoFactor.regenerate_recovery_codes(user)
    refute Enum.any?(old, &(&1 in new))
    assert TwoFactor.verify(user, hd(old)) == :error
    assert TwoFactor.verify(user, hd(new)) == :ok
  end

  test "disable turns it off and forgets the secret", %{user: user} do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    {:ok, _} = TwoFactor.confirm_enrollment(user, code_for(secret))

    assert TwoFactor.disable(user) == :ok
    refute TwoFactor.enabled_for?(user)
    assert TwoFactor.verify(user, code_for(secret)) == :error
  end

  test "verify and regenerate are errors without active two-factor", %{user: user} do
    assert TwoFactor.verify(user, "123456") == :error
    assert TwoFactor.regenerate_recovery_codes(user) == :error
    assert TwoFactor.recovery_codes_remaining(user) == 0
  end

  describe "remembered devices" do
    setup %{user: user} do
      put_config(
        encryption_key: Base.encode64(:crypto.strong_rand_bytes(32)),
        two_factor: [issuer: "Test", recovery_codes: 4, remember_device_days: 30]
      )

      %{secret: secret} = TwoFactor.begin_enrollment(user)
      {:ok, _} = TwoFactor.confirm_enrollment(user, code_for(secret))

      conn =
        Plug.Test.conn(:get, "/")
        |> Map.put(:secret_key_base, String.duplicate("k", 64))
        |> Dwarpal.Auth.trust_device(user)

      %{device: conn}
    end

    defp next_request(conn) do
      Plug.Test.conn(:get, "/")
      |> Map.put(:secret_key_base, String.duplicate("k", 64))
      |> Plug.Test.recycle_cookies(Plug.Conn.send_resp(conn, 200, ""))
    end

    test "is trusted on the next request", %{user: user, device: device} do
      assert Dwarpal.Auth.device_trusted?(next_request(device), user)
    end

    test "is forgotten after a new password", %{user: user, device: device} do
      {:ok, user} =
        Dwarpal.Accounts.reset_user_password(user, %{password: "another long password 1"})

      refute Dwarpal.Auth.device_trusted?(next_request(device), user)
    end

    test "is forgotten after two-factor is set up again", %{user: user, device: device} do
      :ok = TwoFactor.disable(user)
      %{secret: secret} = TwoFactor.begin_enrollment(user)
      {:ok, _} = TwoFactor.confirm_enrollment(user, code_for(secret))

      refute Dwarpal.Auth.device_trusted?(next_request(device), user)
    end
  end

  test "a recovery code is used up even by requests that read it at the same time", %{user: user} do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    {:ok, [code | _]} = TwoFactor.confirm_enrollment(user, code_for(secret))

    results =
      1..5
      |> Task.async_stream(fn _ -> TwoFactor.verify(user, code) end, max_concurrency: 5)
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.count(results, &(&1 == :ok)) == 1
  end

  describe "the two_factor.enabled setting" do
    test "is on only when the flag is set and the key is present", %{user: _user} do
      Dwarpal.Settings.put("two_factor.enabled", true)
      assert Dwarpal.Settings.enabled?("two_factor.enabled")
    end

    test "stays off without an encryption key", %{user: _user} do
      put_config(encryption_key: nil)
      Dwarpal.Settings.put("two_factor.enabled", true)
      refute Dwarpal.Settings.enabled?("two_factor.enabled")
    end
  end
end
