defmodule Dwarpal.TwoFactor do
  @moduledoc """
  Two-factor sign-in with an authenticator app (TOTP) and one-time recovery
  codes (ID-12).

  The TOTP secret is encrypted at rest with `Dwarpal.Crypto` (so it needs
  `encryption_key` in config); recovery codes are stored only as Argon2 hashes
  and each works once. A user has at most one row (`Dwarpal.Accounts.UserTotp`):
  it is *pending* from `begin_enrollment/1` until `confirm_enrollment/2` proves a
  first code, then *active*.

  `verify/2` accepts either a current TOTP code (with one period of clock drift
  either way) or an unused recovery code, consuming the recovery code on use.

  Whether two-factor is offered at all is `Dwarpal.Settings.enabled?(\"two_factor.enabled\")`,
  which is false until `encryption_key` is set. This module is the per-user
  state and the sign-in challenge; it does not decide whether a given account is
  required to use it.
  """

  import Ecto.Query

  alias Dwarpal.{Config, Crypto}
  alias Dwarpal.Accounts.{User, UserTotp}

  @recovery_entropy_bytes 5
  @drift_periods [-1, 0, 1]

  @doc "True when the user has active two-factor."
  @spec enabled_for?(User.t()) :: boolean()
  def enabled_for?(%User{} = user), do: match?(%UserTotp{confirmed_at: %DateTime{}}, row(user))

  @doc "True when the user has started but not confirmed enrollment."
  @spec pending?(User.t()) :: boolean()
  def pending?(%User{} = user), do: match?(%UserTotp{confirmed_at: nil}, row(user))

  @doc """
  Starts (or restarts) enrollment: stores a fresh, pending, encrypted secret and
  returns the base32 secret and the `otpauth://` URI to show as a QR code or for
  manual entry. Call `confirm_enrollment/2` next.
  """
  @spec begin_enrollment(User.t()) :: %{secret: String.t(), uri: String.t()}
  def begin_enrollment(%User{} = user) do
    secret = NimbleTOTP.secret()
    repo().delete_all(from t in UserTotp, where: t.user_id == ^user.id)
    repo().insert!(%UserTotp{user_id: user.id, secret: Crypto.encrypt(secret)})

    %{secret: Base.encode32(secret, padding: false), uri: otpauth_uri(user, secret)}
  end

  @doc """
  Confirms a pending enrollment with a code from the authenticator app. On
  success two-factor becomes active and the one-time recovery codes are returned
  once, in plain text, to show the user. `:error` if there is no pending
  enrollment or the code is wrong.
  """
  @spec confirm_enrollment(User.t(), String.t()) :: {:ok, [String.t()]} | :error
  def confirm_enrollment(%User{} = user, code) when is_binary(code) do
    with %UserTotp{confirmed_at: nil, secret: ciphertext} = row <- row(user),
         {:ok, secret} <- Crypto.decrypt(ciphertext),
         true <- valid_totp?(secret, code) do
      {codes, hashes} = build_recovery_codes()

      row
      |> Ecto.Changeset.change(confirmed_at: now(), recovery_hashes: hashes)
      |> repo().update!()

      {:ok, codes}
    else
      _ -> :error
    end
  end

  @doc """
  Checks a second factor for an account with active two-factor: a current TOTP
  code, or an unused recovery code (which is consumed). Returns `:ok` or
  `:error`.
  """
  @spec verify(User.t(), String.t()) :: :ok | :error
  def verify(%User{} = user, code) when is_binary(code) do
    case row(user) do
      %UserTotp{confirmed_at: %DateTime{}} = row ->
        if valid_totp_row?(row, code), do: :ok, else: consume_recovery_code(row, code)

      _ ->
        :error
    end
  end

  @doc """
  Turns two-factor off for the user, discarding the secret and recovery codes.
  Refused with `{:error, :required}` while a rule asks for it and the person has
  no passkey (see `Dwarpal.TwoFactorPolicy`). `force: true` is for an operator
  resetting an account.
  """
  @spec disable(User.t(), keyword()) :: :ok | {:error, :required}
  def disable(%User{} = user, opts \\ []) do
    if opts[:force] || not kept_by_rule?(user) do
      repo().delete_all(from t in UserTotp, where: t.user_id == ^user.id)
      :ok
    else
      {:error, :required}
    end
  end

  defp kept_by_rule?(user) do
    enabled_for?(user) and Dwarpal.TwoFactorPolicy.required_of?(user) and
      not (Dwarpal.Passkeys.enabled?() and Dwarpal.Passkeys.any?(user))
  end

  @doc "How many unused recovery codes the user has left."
  @spec recovery_codes_remaining(User.t()) :: non_neg_integer()
  def recovery_codes_remaining(%User{} = user) do
    case row(user) do
      %UserTotp{recovery_hashes: hashes} -> length(hashes)
      _ -> 0
    end
  end

  @doc """
  Replaces the user's recovery codes with a fresh set, returned once in plain
  text. `:error` unless two-factor is active.
  """
  @spec regenerate_recovery_codes(User.t()) :: {:ok, [String.t()]} | :error
  def regenerate_recovery_codes(%User{} = user) do
    case row(user) do
      %UserTotp{confirmed_at: %DateTime{}} = row ->
        {codes, hashes} = build_recovery_codes()
        row |> Ecto.Changeset.change(recovery_hashes: hashes) |> repo().update!()
        {:ok, codes}

      _ ->
        :error
    end
  end

  defp row(%User{id: id}), do: repo().get_by(UserTotp, user_id: id)

  defp valid_totp_row?(%UserTotp{secret: ciphertext}, code) do
    case Crypto.decrypt(ciphertext) do
      {:ok, secret} -> valid_totp?(secret, code)
      :error -> false
    end
  end

  defp valid_totp?(secret, code) do
    code = String.replace(code, ~r/\s/, "")
    now = System.os_time(:second)
    Enum.any?(@drift_periods, &NimbleTOTP.valid?(secret, code, time: now + &1 * 30))
  end

  defp consume_recovery_code(%UserTotp{recovery_hashes: hashes} = row, code) do
    normalized = normalize_recovery(code)

    case Enum.find(hashes, &Argon2.verify_pass(normalized, &1)) do
      nil ->
        Argon2.no_user_verify()
        :error

      used ->
        row
        |> Ecto.Changeset.change(recovery_hashes: List.delete(hashes, used))
        |> repo().update!()

        :ok
    end
  end

  defp build_recovery_codes do
    count = Config.get([:two_factor, :recovery_codes])

    codes =
      for _ <- 1..count,
          do: Base.encode32(:crypto.strong_rand_bytes(@recovery_entropy_bytes), padding: false)

    {codes, Enum.map(codes, &Argon2.hash_pwd_salt(normalize_recovery(&1)))}
  end

  defp normalize_recovery(code), do: code |> String.replace(~r/[\s-]/, "") |> String.upcase()

  defp otpauth_uri(%User{email: email}, secret) do
    issuer = Config.get([:two_factor, :issuer])
    NimbleTOTP.otpauth_uri("#{issuer}:#{email}", secret, issuer: issuer)
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
  defp repo, do: Config.get(:repo)
end
