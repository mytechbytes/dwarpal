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
  either way) or an unused recovery code. Both work once: a code from a period
  already used, or an earlier one, is refused. After `lockout.max_attempts`
  wrong codes in a row no code is accepted for `lockout.duration_minutes`, the
  event `user.two_factor_locked` is written to the audit log, and a sign-in
  that was waiting for its code has to start again.

  Whether two-factor is offered at all is `Dwarpal.Settings.enabled?(\"two_factor.enabled\")`,
  which is false until `encryption_key` is set. This module is the per-user
  state and the sign-in challenge; it does not decide whether a given account is
  required to use it.
  """

  import Ecto.Query

  alias Dwarpal.{Audit, Config, Crypto, Settings}
  alias Dwarpal.Accounts.{User, UserTotp}

  @recovery_entropy_bytes 5
  @drift_periods [-1, 0, 1]
  @period 30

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
    Dwarpal.Impersonation.forbid!(user)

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
    Dwarpal.Impersonation.forbid!(user)

    with %UserTotp{confirmed_at: nil, secret: ciphertext} = row <- row(user),
         {:ok, secret} <- Crypto.decrypt(ciphertext),
         step when is_integer(step) <- totp_step(secret, code) do
      {codes, hashes} = build_recovery_codes()

      row
      |> Ecto.Changeset.change(confirmed_at: now(), recovery_hashes: hashes, last_step: step)
      |> repo().update!()

      {:ok, codes}
    else
      _ -> :error
    end
  end

  @doc """
  Checks a second factor for an account with active two-factor: a current TOTP
  code, or an unused recovery code (which is consumed). Returns `:ok` or
  `:error`. `:error` also while `locked?/1`.
  """
  @spec verify(User.t(), String.t()) :: :ok | :error
  def verify(%User{} = user, code) when is_binary(code) do
    case row(user) do
      %UserTotp{confirmed_at: %DateTime{}} = row ->
        cond do
          locked_row?(row) -> :error
          accept_totp(row, code) == :ok -> succeeded(row)
          consume_recovery_code(row, code) == :ok -> succeeded(row)
          true -> failed(user, row)
        end

      _ ->
        :error
    end
  end

  @doc false
  def device_stamp(%User{} = user) do
    enrolment =
      case row(user) do
        %UserTotp{id: id} -> id
        nil -> ""
      end

    :crypto.hash(:sha256, [user.hashed_password || "", 0, enrolment])
    |> Base.url_encode64(padding: false)
  end

  @doc "True while codes are refused because too many wrong ones were entered."
  @spec locked?(User.t()) :: boolean()
  def locked?(%User{} = user), do: locked_row?(row(user))

  @doc """
  Turns two-factor off for the user, discarding the secret and recovery codes.
  Refused with `{:error, :required}` while a rule asks for it and the person has
  no passkey (see `Dwarpal.TwoFactorPolicy`). `force: true` is for an operator
  resetting an account.
  """
  @spec disable(User.t(), keyword()) :: :ok | {:error, :required}
  def disable(%User{} = user, opts \\ []) do
    Dwarpal.Impersonation.forbid!(user)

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
    Dwarpal.Impersonation.forbid!(user)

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

  defp locked_row?(%UserTotp{locked_until: %DateTime{} = until}),
    do: DateTime.compare(until, DateTime.utc_now()) == :gt

  defp locked_row?(_row), do: false

  defp accept_totp(%UserTotp{id: id, secret: ciphertext}, code) do
    with {:ok, secret} <- Crypto.decrypt(ciphertext),
         step when is_integer(step) <- totp_step(secret, code),
         # One statement, so two requests with the same code cannot both pass.
         {1, _} <-
           repo().update_all(
             from(t in UserTotp,
               where: t.id == ^id and (is_nil(t.last_step) or t.last_step < ^step)
             ),
             set: [last_step: step]
           ) do
      :ok
    else
      _ -> :error
    end
  end

  # The period the code belongs to, or nil.
  defp totp_step(secret, code) do
    code = String.replace(code, ~r/\s/, "")
    now = System.os_time(:second)

    Enum.find_value(@drift_periods, fn drift ->
      time = now + drift * @period
      if NimbleTOTP.valid?(secret, code, time: time), do: div(time, @period)
    end)
  end

  defp succeeded(%UserTotp{id: id}) do
    repo().update_all(from(t in UserTotp, where: t.id == ^id),
      set: [failed_attempts: 0, locked_until: nil]
    )

    :ok
  end

  defp failed(user, %UserTotp{id: id}) do
    query = from(t in UserTotp, where: t.id == ^id, select: t.failed_attempts)
    {_, attempts} = repo().update_all(query, inc: [failed_attempts: 1])

    if Enum.any?(attempts, &(&1 >= Settings.get("lockout.max_attempts"))), do: lock_out(user, id)

    :error
  end

  defp lock_out(user, id) do
    minutes = Settings.get("lockout.duration_minutes")
    until = DateTime.add(now(), minutes * 60, :second)

    repo().update_all(from(t in UserTotp, where: t.id == ^id),
      set: [failed_attempts: 0, locked_until: until]
    )

    Audit.log("user.two_factor_locked", actor: user, metadata: %{minutes: minutes})
  end

  defp consume_recovery_code(%UserTotp{recovery_hashes: hashes} = row, code) do
    normalized = normalize_recovery(code)

    case Enum.find(hashes, &Argon2.verify_pass(normalized, &1)) do
      nil ->
        Argon2.no_user_verify()
        :error

      used ->
        # One statement, so two requests cannot both use the same code.
        query =
          from(t in UserTotp,
            where: t.id == ^row.id and fragment("? = ANY(?)", ^used, t.recovery_hashes),
            update: [
              set: [recovery_hashes: fragment("array_remove(?, ?)", t.recovery_hashes, ^used)]
            ]
          )

        case repo().update_all(query, []) do
          {1, _} -> :ok
          _ -> :error
        end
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
