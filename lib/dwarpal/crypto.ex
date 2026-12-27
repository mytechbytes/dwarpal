defmodule Dwarpal.Crypto do
  @moduledoc """
  Encrypts small secrets at rest with AES-256-GCM, keyed by `encryption_key`
  from config (ID-12): two-factor secrets, single sign-on client secrets,
  webhook signing secrets and signed API key secrets. Recovery codes are
  hashed, not encrypted, and passwords use Argon2.

  The key is base64 of 32 random bytes. A blob is `iv <> tag <> ciphertext`, so
  it is self-contained: the 12-byte random IV makes each encryption unique and
  the 16-byte GCM tag authenticates it on decryption.

  ## Changing the key

  Set the new key as `encryption_key`, move the old one to
  `previous_encryption_keys`, and deploy. Then run
  `mix dwarpal.encryption.rotate`, and take the old key out once it reports
  nothing left. See `Dwarpal.Crypto.Rotation`.
  """

  @aad "dwarpal/v1"
  @iv_size 12
  @tag_size 16

  @doc "True when `encryption_key` is set, so secrets can be encrypted."
  @spec configured?() :: boolean()
  def configured?, do: key() != nil

  @doc "Encrypts `plaintext`. Raises when `encryption_key` is not set."
  @spec encrypt(binary()) :: binary()
  def encrypt(plaintext) when is_binary(plaintext) do
    iv = :crypto.strong_rand_bytes(@iv_size)

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key!(), iv, plaintext, @aad, true)

    iv <> tag <> ciphertext
  end

  @doc "Decrypts a blob from `encrypt/1`. `:error` if it is tampered or no key fits."
  @spec decrypt(binary()) :: {:ok, binary()} | :error
  def decrypt(blob) when is_binary(blob) do
    Enum.reduce_while([key!() | previous_keys()], :error, fn key, :error ->
      case decrypt_with(blob, key) do
        :error -> {:cont, :error}
        ok -> {:halt, ok}
      end
    end)
  end

  def decrypt(_), do: :error

  @doc "True when `blob` was encrypted with the current key, not an earlier one."
  @spec current?(binary()) :: boolean()
  def current?(blob), do: decrypt_with(blob, key!()) != :error

  defp decrypt_with(
         <<iv::binary-size(@iv_size), tag::binary-size(@tag_size), ciphertext::binary>>,
         key
       ) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, ciphertext, @aad, tag, false) do
      plaintext when is_binary(plaintext) -> {:ok, plaintext}
      :error -> :error
    end
  end

  defp decrypt_with(_, _), do: :error

  defp previous_keys, do: Enum.map(Dwarpal.Config.get(:previous_encryption_keys), &decode/1)

  defp key, do: Dwarpal.Config.get(:encryption_key) |> decode()
  defp key!, do: key() || raise("Dwarpal: encryption_key is not configured")

  defp decode(nil), do: nil
  defp decode(base64) when is_binary(base64), do: Base.decode64!(base64)
end
