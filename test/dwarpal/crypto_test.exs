defmodule Dwarpal.CryptoTest do
  # Not async: changes the global encryption_key config.
  use ExUnit.Case, async: false

  import Dwarpal.ConfigHelpers

  alias Dwarpal.Crypto

  @key Base.encode64(:crypto.strong_rand_bytes(32))

  describe "with an encryption key" do
    setup do
      put_config(encryption_key: @key)
      :ok
    end

    test "round-trips plaintext" do
      blob = Crypto.encrypt("the totp secret")
      assert Crypto.decrypt(blob) == {:ok, "the totp secret"}
    end

    test "each encryption is unique (random IV)" do
      refute Crypto.encrypt("same") == Crypto.encrypt("same")
    end

    test "a tampered blob does not decrypt" do
      <<first, rest::binary>> = Crypto.encrypt("the totp secret")
      assert Crypto.decrypt(<<rem(first + 1, 256), rest::binary>>) == :error
    end

    test "garbage does not decrypt" do
      assert Crypto.decrypt("not a blob") == :error
    end

    test "a different key does not decrypt" do
      blob = Crypto.encrypt("the totp secret")
      put_config(encryption_key: Base.encode64(:crypto.strong_rand_bytes(32)))
      assert Crypto.decrypt(blob) == :error
    end

    test "configured? is true" do
      assert Crypto.configured?()
    end
  end

  test "without a key, encryption is not configured and encrypt raises" do
    put_config(encryption_key: nil)
    refute Crypto.configured?()
    assert_raise RuntimeError, ~r/encryption_key/, fn -> Crypto.encrypt("x") end
  end
end
