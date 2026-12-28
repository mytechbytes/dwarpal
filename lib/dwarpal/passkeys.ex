defmodule Dwarpal.Passkeys do
  @moduledoc """
  Passwordless sign-in with passkeys (WebAuthn / FIDO2, ID-13).

  A passkey is a public–private key pair held by the user's device or security
  key. The private key never leaves the authenticator; the server keeps only the
  public key and a signature counter (`Dwarpal.Accounts.Passkey`). Signing in
  proves possession of the private key through a challenge–response, so there is
  no shared secret to phish or leak.

  The browser does the key work through the WebAuthn JavaScript API; this module
  drives the two server-side ceremonies with the [Wax](https://hex.pm/packages/wax_)
  library:

    * **Registration** — `registration_options/2` builds a challenge to pass to
      `navigator.credentials.create`; `register/4` verifies the authenticator's
      response and stores the new passkey. Done from the account settings screen.
    * **Authentication** — `authentication_options/1` builds a challenge (naming
      the account's registered passkeys) for `navigator.credentials.get`;
      `authenticate/3` verifies the response and returns the matching passkey,
      advancing its signature counter. Drives the "Sign in with a passkey"
      option, which identifies the account by email first.

  Each ceremony is two requests, so keep the `Wax.Challenge` returned by the
  `*_options/*` functions between them — in a LiveView's socket assigns, say —
  and hand it back to `register/4` or `authenticate/3`.

  The feature is off until the `passkeys.enabled` setting is on *and* `rp_id` and
  `origin` are configured (`Dwarpal.Config`), because WebAuthn is bound to an
  exact relying-party id and origin:

      config :dwarpal,
        passkeys: [enabled: true, rp_id: "example.com", origin: "https://example.com"]

  List a user's passkeys with `list/1`, remove one with `delete/2`.
  """

  import Ecto.Query

  alias Dwarpal.Accounts.{Passkey, User, UserToken}

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc "True when passkeys are turned on and configured (`passkeys.enabled`)."
  @spec enabled?() :: boolean()
  def enabled?, do: Dwarpal.Settings.enabled?("passkeys.enabled")

  @doc "A user's registered passkeys, newest first."
  @spec list(User.t()) :: [Passkey.t()]
  def list(%User{} = user) do
    repo().all(from p in Passkey, where: p.user_id == ^user.id, order_by: [desc: p.inserted_at])
  end

  @doc "True when the user has at least one passkey."
  @spec any?(User.t()) :: boolean()
  def any?(%User{} = user) do
    repo().exists?(from p in Passkey, where: p.user_id == ^user.id)
  end

  @doc "Removes one of the user's passkeys. Removing one they do not own changes nothing."
  @spec delete(User.t(), Ecto.UUID.t()) :: :ok
  def delete(%User{} = user, id) do
    Dwarpal.Impersonation.forbid!(user)

    if last_one_a_rule_needs?(user, id) do
      {:error, :required}
    else
      repo().delete_all(from p in Passkey, where: p.user_id == ^user.id and p.id == ^id)
      :ok
    end
  end

  # SE-09: not the only second factor of someone a rule asks for one.
  defp last_one_a_rule_needs?(user, id) do
    match?([%{id: ^id}], list(user)) and Dwarpal.TwoFactorPolicy.required_of?(user) and
      not (Dwarpal.Settings.enabled?("two_factor.enabled") and
             Dwarpal.TwoFactor.enabled_for?(user))
  end

  @doc """
  A fresh registration challenge (keep it) and the options to pass to
  `navigator.credentials.create`, as a map ready to JSON-encode (binaries are
  base64url without padding). `excludeCredentials` lists the user's existing
  passkeys so one device is not registered twice.
  """
  @spec registration_options(User.t(), keyword()) :: {Wax.Challenge.t(), map()}
  def registration_options(%User{} = user, opts \\ []) do
    Dwarpal.Impersonation.forbid!(user)

    challenge = Wax.new_registration_challenge(wax_opts(opts))

    options = %{
      "challenge" => b64(challenge.bytes),
      "rp" => %{"id" => rp_id(), "name" => rp_name()},
      "user" => %{
        "id" => b64(user.id),
        "name" => user.email,
        "displayName" => user.email
      },
      "pubKeyCredParams" => [
        %{"type" => "public-key", "alg" => -7},
        %{"type" => "public-key", "alg" => -257}
      ],
      "timeout" => timeout(),
      "attestation" => "none",
      "authenticatorSelection" => %{
        "residentKey" => "preferred",
        "userVerification" => user_verification()
      },
      "excludeCredentials" => credential_descriptors(list(user))
    }

    {challenge, options}
  end

  @doc """
  Verifies the authenticator's registration response and stores the new passkey
  under `label`. `response` carries the base64url `"attestationObject"` and
  `"clientDataJSON"` from `navigator.credentials.create`. Pass the `challenge`
  from `registration_options/2`.

  Returns `{:ok, passkey}`, or `{:error, reason}` — `:invalid` (the response did
  not verify) or a changeset (e.g. the credential is already registered).
  """
  @spec register(User.t(), map(), Wax.Challenge.t(), String.t()) ::
          {:ok, Passkey.t()} | {:error, :invalid | Ecto.Changeset.t()}
  def register(%User{} = user, response, %Wax.Challenge{} = challenge, label) do
    Dwarpal.Impersonation.forbid!(user)

    with %{"attestationObject" => att_b64, "clientDataJSON" => client_b64} <- response,
         {:ok, att_obj} <- unb64(att_b64),
         {:ok, client_data} <- unb64(client_b64),
         {:ok, {auth_data, _result}} <- wax_register(att_obj, client_data, challenge) do
      cred = auth_data.attested_credential_data

      %Passkey{user_id: user.id}
      |> Passkey.changeset(%{
        credential_id: cred.credential_id,
        public_key: Passkey.encode_cose_key(cred.credential_public_key),
        sign_count: auth_data.sign_count || 0,
        aaguid: cred.aaguid,
        label: label
      })
      |> repo().insert()
    else
      {:error, %Ecto.Changeset{}} = error -> error
      _ -> {:error, :invalid}
    end
  end

  @doc """
  A fresh authentication challenge (keep it) and the options to pass to
  `navigator.credentials.get`, naming the account's registered passkeys in
  `allowCredentials`. Returns `{:error, :no_passkeys}` when the user has none.
  """
  @spec authentication_options(User.t()) ::
          {:ok, Wax.Challenge.t(), map()} | {:error, :no_passkeys}
  def authentication_options(%User{} = user) do
    passkeys = list(user)

    if passkeys == [] do
      {:error, :no_passkeys}
    else
      challenge = Wax.new_authentication_challenge(wax_opts(credentials: credentials(passkeys)))

      options = %{
        "challenge" => b64(challenge.bytes),
        "rpId" => rp_id(),
        "timeout" => timeout(),
        "userVerification" => user_verification(),
        "allowCredentials" => credential_descriptors(passkeys)
      }

      {:ok, challenge, options}
    end
  end

  @doc """
  Verifies the authenticator's assertion for `user` and returns the passkey that
  signed it, with its signature counter advanced. `response` carries the
  base64url `"credentialId"`, `"authenticatorData"`, `"signature"` and
  `"clientDataJSON"` from `navigator.credentials.get`. Pass the `challenge` from
  `authentication_options/1`.

  Returns `{:ok, passkey}`, or `{:error, :invalid}` when the assertion does not
  verify or names a credential this user has not registered.
  """
  @spec authenticate(User.t(), map(), Wax.Challenge.t()) ::
          {:ok, Passkey.t()} | {:error, :invalid}
  def authenticate(%User{} = user, response, %Wax.Challenge{} = challenge) do
    with %{
           "credentialId" => cred_b64,
           "authenticatorData" => auth_b64,
           "signature" => sig_b64,
           "clientDataJSON" => client_b64
         } <- response,
         {:ok, credential_id} <- unb64(cred_b64),
         {:ok, auth_data_bin} <- unb64(auth_b64),
         {:ok, signature} <- unb64(sig_b64),
         {:ok, client_data} <- unb64(client_b64),
         %Passkey{} = passkey <- find(user, credential_id),
         {:ok, auth_data} <-
           wax_authenticate(
             credential_id,
             auth_data_bin,
             signature,
             client_data,
             challenge,
             [{credential_id, Passkey.cose_key(passkey)}]
           ) do
      {:ok, touch(passkey, auth_data.sign_count)}
    else
      _ -> {:error, :invalid}
    end
  end

  @doc """
  Checks the short-lived token the sign-in screen signed with
  `Phoenix.Token.sign(endpoint, "passkey login", user.id)` and uses it up.
  Returns `{:ok, user_id}` once, then `:error`.
  """
  @spec redeem_login_token(atom() | Plug.Conn.t(), String.t()) :: {:ok, Ecto.UUID.t()} | :error
  def redeem_login_token(endpoint, token) when is_binary(token) do
    max_age = Dwarpal.Config.get([:tokens, :passkey_login_ttl_seconds])

    with {:ok, user_id} <-
           Phoenix.Token.verify(endpoint, "passkey login", token, max_age: max_age),
         row = %UserToken{
           user_id: user_id,
           context: "passkey_used",
           token: :crypto.hash(:sha256, token)
         },
         {:ok, _} <- use_once(row) do
      {:ok, user_id}
    else
      _ -> :error
    end
  end

  # The unique index on context and token lets the first caller through.
  defp use_once(row) do
    row
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.unique_constraint(:token, name: :dwarpal_user_tokens_context_token_index)
    |> repo().insert(insert_opts())
  end

  # A request is normally not in a transaction, and a savepoint needs one.
  defp insert_opts, do: if(repo().in_transaction?(), do: [mode: :savepoint], else: [])

  ## Internals

  defp find(user, credential_id) do
    repo().one(
      from p in Passkey, where: p.user_id == ^user.id and p.credential_id == ^credential_id
    )
  end

  defp touch(passkey, sign_count) do
    {:ok, updated} =
      passkey
      |> Ecto.Changeset.change(
        sign_count: max(sign_count || 0, passkey.sign_count),
        last_used_at: DateTime.utc_now() |> DateTime.truncate(:second)
      )
      |> repo().update()

    updated
  end

  defp credentials(passkeys), do: Enum.map(passkeys, &{&1.credential_id, Passkey.cose_key(&1)})

  defp credential_descriptors(passkeys) do
    for p <- passkeys, do: %{"type" => "public-key", "id" => b64(p.credential_id)}
  end

  # Common Wax options: the relying party and origin this server runs as.
  defp wax_opts(extra) do
    [origin: origin(), rp_id: rp_id()]
    |> Keyword.merge(extra)
  end

  # The ceremony verification is wrapped so a test can stand in for the real
  # WebAuthn crypto. With nothing configured it is Wax itself.
  defp wax_register(att_obj, client_data, challenge) do
    case Dwarpal.Config.get([:passkeys, :register_verify]) do
      nil -> Wax.register(att_obj, client_data, challenge)
      fun when is_function(fun, 3) -> fun.(att_obj, client_data, challenge)
      {m, f, a} -> apply(m, f, [att_obj, client_data, challenge | a])
    end
  end

  defp wax_authenticate(cred_id, auth_data, sig, client_data, challenge, credentials) do
    case Dwarpal.Config.get([:passkeys, :authenticate_verify]) do
      nil ->
        Wax.authenticate(cred_id, auth_data, sig, client_data, challenge, credentials)

      fun when is_function(fun, 6) ->
        fun.(cred_id, auth_data, sig, client_data, challenge, credentials)

      {m, f, a} ->
        apply(m, f, [cred_id, auth_data, sig, client_data, challenge, credentials | a])
    end
  end

  defp rp_id, do: Dwarpal.Config.get([:passkeys, :rp_id])
  defp rp_name, do: Dwarpal.Config.get([:passkeys, :rp_name])
  defp origin, do: Dwarpal.Config.get([:passkeys, :origin])
  defp user_verification, do: Dwarpal.Config.get([:passkeys, :user_verification])
  defp timeout, do: Dwarpal.Config.get([:passkeys, :timeout])

  defp b64(bin), do: Base.url_encode64(bin, padding: false)
  defp unb64(str) when is_binary(str), do: Base.url_decode64(str, padding: false)
  defp unb64(_), do: :error
end
