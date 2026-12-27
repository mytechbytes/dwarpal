defmodule Dwarpal.ApiTokens do
  @moduledoc """
  API tokens for non-browser clients (AT-02, TK-01).

  Three token types:

    * **Access** — a short-lived, signed token carrying the user id and scopes.
      Verified with no database hit, so it cannot be revoked before it expires
      (`tokens.access_ttl_minutes`). Minted at sign-in and on refresh; carries
      full user access. Its format is set by `tokens.access_format`: the default
      `:internal` is Dwarpal's own `Plug.Crypto` HMAC token (verifiable only
      here); `:jwt` is a standard RS256 JWT any client or gateway can verify
      against the JWKS endpoint (`jwks/0`) with the public key (TK-03).
      Verification accepts **both** formats, so changing the format never
      rejects a token minted in the last few minutes.
    * **Refresh** — a long-lived, opaque token stored as a SHA-256 hash
      (`tokens.refresh_ttl_days`). `refresh/1` exchanges it for a new pair and
      marks it used. Presenting a used one again revokes every token of that
      sign-in (its family), writes `api_token.reuse_detected` and tells the
      user; a repeat within 10 seconds, as a retrying client might send, is
      only refused.
    * **Personal** — a user-created opaque token (TK-01), stored hashed, used
      directly as the bearer credential, with its own name, scopes and expiry.

  The feature stays off until `token_signing_secret` is set and
  `api_tokens.enabled` is on (`enabled?/0`). Raw token values are returned once,
  at creation, and never stored.

  Every user token is refused while the account is suspended or waiting to be
  deleted. Suspension, a sign-in reset and a password change or reset also
  delete refresh tokens; the two resets delete personal tokens too.
  """
  use Gettext, backend: Dwarpal.Gettext

  import Ecto.Query, warn: false

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.{ApiToken, User}
  alias Dwarpal.Audit

  @access_salt "dwarpal/api/access"
  @prefix "dwp_"
  @rand_size 32
  @hash_algorithm :sha256
  @retry_seconds 10

  defp repo, do: Dwarpal.Config.get(:repo)

  defp secret do
    Dwarpal.Config.get(:token_signing_secret) |> Base.decode64!()
  end

  @doc "True when API tokens are on and the signing secret is set."
  @spec enabled?() :: boolean()
  def enabled?, do: Dwarpal.Settings.enabled?("api_tokens.enabled")

  ## Access + refresh (AT-02)

  @doc """
  Issues a fresh access/refresh pair for `user`. The access token is signed and
  short-lived; the refresh token is stored hashed. Returns the raw values —
  `%{access: _, refresh: _, access_expires_at: _}` — which are the only time
  they are available in full.
  """
  @spec issue_pair(User.t()) :: %{
          access: String.t(),
          refresh: String.t(),
          access_expires_at: DateTime.t()
        }
  def issue_pair(%User{} = user), do: issue_pair(user, Ecto.UUID.generate())

  defp issue_pair(user, family_id) do
    {raw_refresh, token} = build_opaque(user, "refresh", [], nil, refresh_expiry())
    repo().insert!(Ecto.Changeset.put_change(token, :family_id, family_id))

    %{
      access: sign_access(user.id, ["*"]),
      refresh: raw_refresh,
      access_expires_at: access_expiry()
    }
  end

  @doc """
  Exchanges a refresh token for a new pair in the same family. The old one is
  kept, marked used, so that using it again is noticed (see the module docs).
  Returns `{:ok, pair}` or `:error` when the token is unknown, expired, used or
  not a refresh token, or the account is blocked.
  """
  @spec refresh(String.t()) :: {:ok, map()} | :error
  def refresh(raw) when is_binary(raw) do
    case fetch_opaque(raw, "refresh") do
      %ApiToken{used_at: nil, user: %User{} = user} = token ->
        if expired?(token) or blocked?(user), do: :error, else: rotate(token, user)

      %ApiToken{used_at: used_at, user: %User{} = user} = token ->
        if DateTime.diff(DateTime.utc_now(), used_at) >= @retry_seconds,
          do: revoke_family(token, user)

        :error

      nil ->
        :error
    end
  end

  # Marked and replaced together, and only once if two requests arrive at once.
  defp rotate(token, user) do
    repo().transaction(fn ->
      unused = from t in ApiToken, where: t.id == ^token.id and is_nil(t.used_at)

      case repo().update_all(unused, set: [used_at: now()]) do
        {1, _} -> issue_pair(user, token.family_id || token.id)
        {0, _} -> repo().rollback(:used)
      end
    end)
    |> case do
      {:ok, pair} -> {:ok, pair}
      {:error, _} -> :error
    end
  end

  defp revoke_family(token, user) do
    family = token.family_id || token.id

    {count, _} =
      repo().delete_all(
        from t in ApiToken,
          where: t.kind == "refresh" and (t.family_id == ^family or t.id == ^family)
      )

    # Only whoever removed it reports it.
    if count > 0 do
      Audit.log("api_token.reuse_detected", actor: user, metadata: %{"tokens" => count})

      Dwarpal.Notifications.notify(user, :api_token_reuse, fn _ ->
        %{
          title: dgettext("emails", "A sign-in token was used twice"),
          body:
            dgettext(
              "emails",
              "That app has been signed out. If this was not you, change your password."
            )
        }
      end)
    end
  end

  @doc """
  Verifies a signed access token, in either format (TK-03): a three-segment
  value is read as a JWT, anything else as the internal token. Returns
  `{:ok, %{user_id:, scopes:}}` or `:error`.
  """
  @spec verify_access(String.t()) :: {:ok, %{user_id: binary(), scopes: [String.t()]}} | :error
  def verify_access(token) when is_binary(token) do
    # Both formats are three base64 segments, so there is no cheap way to tell
    # them apart; try the internal token first, then the JWT. A token of one
    # format never verifies as the other (the signatures differ), so trying both
    # is safe and lets a format switch accept tokens minted just before it.
    case verify_internal(token) do
      {:ok, result} -> {:ok, result}
      :error -> verify_jwt(token)
    end
  end

  defp verify_internal(token) do
    max_age = Dwarpal.Config.get([:tokens, :access_ttl_minutes]) * 60

    case Plug.Crypto.verify(secret(), @access_salt, token, max_age: max_age) do
      {:ok, %{"uid" => uid, "scopes" => scopes}} -> {:ok, %{user_id: uid, scopes: scopes}}
      _ -> :error
    end
  end

  @doc """
  The JSON Web Key Set for the RS256 access tokens (TK-03): the public half of
  the signing key plus any `extra_public_keys`, each under its RFC-7638
  thumbprint `kid`. Serve it at a public endpoint so clients and gateways can
  verify tokens. Empty until `tokens.jwt.signing_key` is set.
  """
  @spec jwks() :: %{String.t() => [map()]}
  def jwks do
    keys =
      Enum.map(public_jwks(), fn {kid, jwk} ->
        {_, map} = JOSE.JWK.to_map(jwk)
        Map.merge(map, %{"kid" => kid, "use" => "sig", "alg" => "RS256"})
      end)

    %{"keys" => keys}
  end

  ## Personal tokens (TK-01)

  @doc """
  Creates a personal access token for `user`. `attrs` may carry `name`, `scopes`
  (a list of strings) and `expires_in_days` (default 365). Returns
  `{:ok, {token, raw}}` with the raw value shown once, or `{:error, changeset}`.
  """
  @spec create_personal_token(User.t(), map()) ::
          {:ok, {ApiToken.t(), String.t()}} | {:error, Ecto.Changeset.t()}
  def create_personal_token(%User{} = user, attrs \\ %{}) do
    name = attrs[:name] || attrs["name"]
    scopes = attrs[:scopes] || attrs["scopes"] || []
    days = attrs[:expires_in_days] || attrs["expires_in_days"]

    {raw, token} = build_opaque(user, "personal", scopes, name, personal_expiry(days))

    case insert_personal(user, token) do
      {:ok, token} ->
        Audit.log("api_token.created", actor: user)
        {:ok, {token, raw}}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  defp insert_personal(%User{credential_lock: lock} = user, token) when not is_nil(lock) do
    changeset =
      token
      |> Ecto.Changeset.change()
      |> Ecto.Changeset.add_error(:name, Dwarpal.Impersonation.refusal(user))

    {:error, %{changeset | action: :insert}}
  end

  defp insert_personal(_user, token), do: repo().insert(token)

  @doc "Lists the user's personal tokens, newest first."
  @spec list_personal_tokens(User.t()) :: [ApiToken.t()]
  def list_personal_tokens(%User{id: id}) do
    repo().all(
      from t in ApiToken,
        where: t.user_id == ^id and t.kind == "personal",
        order_by: [desc: t.inserted_at]
    )
  end

  @doc """
  Revokes one of the user's personal tokens by id. Returns `{:ok, token}` or
  `:error` when the id is not one of this user's personal tokens.
  """
  @spec revoke_personal_token(User.t(), String.t()) :: {:ok, ApiToken.t()} | :error
  def revoke_personal_token(%User{id: id} = user, token_id) do
    with {:ok, uuid} <- Ecto.UUID.cast(token_id),
         %ApiToken{} = token <-
           repo().one(
             from t in ApiToken,
               where: t.id == ^uuid and t.user_id == ^id and t.kind == "personal"
           ),
         {:ok, token} <- repo().delete(token) do
      Audit.log("api_token.revoked", actor: user)
      {:ok, token}
    else
      _ -> :error
    end
  end

  # Deletes the user's refresh tokens, and their personal tokens when
  # `personal: true`. Runs inside the caller's transaction, so the tokens go if
  # and only if the change that blocks them is saved. `:actor` is who did it,
  # when that is not the user.
  @doc false
  @spec revoke_all_for_user(User.t(), keyword()) :: :ok
  def revoke_all_for_user(%User{id: id} = user, opts \\ []) do
    repo().delete_all(from t in ApiToken, where: t.user_id == ^id and t.kind == "refresh")

    if opts[:personal] do
      {count, _} =
        repo().delete_all(from t in ApiToken, where: t.user_id == ^id and t.kind == "personal")

      for _ <- 1..count//1 do
        Audit.log("api_token.revoked",
          actor: opts[:actor] || user,
          metadata: %{"target_id" => id}
        )
      end
    end

    :ok
  end

  ## Bearer authentication (used by `Dwarpal.Auth.fetch_api_token/2`)

  @doc """
  Authenticates a raw bearer value: a personal token (prefix `dwp_`) by hash
  lookup, otherwise a signed access token. Returns `{:ok, user, scopes}` where
  `scopes` is a `MapSet` or `:all`, or `:error`. Touches a personal token's
  `last_used_at`.
  """
  @spec authenticate(String.t()) :: {:ok, User.t(), MapSet.t() | :all} | :error
  def authenticate(@prefix <> _ = raw) do
    with %ApiToken{kind: "personal", user: %User{} = user} = token <-
           fetch_opaque(raw, "personal"),
         false <- expired?(token),
         false <- blocked?(user) do
      touch(token)
      {:ok, user, normalize_scopes(token.scopes)}
    else
      _ -> :error
    end
  end

  def authenticate(raw) when is_binary(raw) do
    with {:ok, %{user_id: uid, scopes: scopes}} <- verify_access(raw),
         %User{} = user <- repo().get(User, uid),
         false <- blocked?(user) do
      {:ok, user, normalize_scopes(scopes)}
    else
      _ -> :error
    end
  end

  ## Helpers

  defp blocked?(user), do: Accounts.suspended?(user) or Accounts.deletion_scheduled?(user)

  defp sign_access(uid, scopes) do
    case Dwarpal.Config.get([:tokens, :access_format]) do
      :jwt -> sign_jwt(uid, scopes)
      _ -> Plug.Crypto.sign(secret(), @access_salt, %{"uid" => uid, "scopes" => scopes})
    end
  end

  ## JWT access tokens (TK-03)

  defp sign_jwt(uid, scopes) do
    jwk = signing_jwk()
    cfg = jwt_config()
    now = System.system_time(:second)
    ttl = Dwarpal.Config.get([:tokens, :access_ttl_minutes]) * 60

    claims = %{
      "iss" => cfg[:issuer],
      "aud" => cfg[:audience],
      "sub" => uid,
      "iat" => now,
      "nbf" => now,
      "exp" => now + ttl,
      "jti" => Base.url_encode64(:crypto.strong_rand_bytes(16), padding: false),
      "scope" => Enum.join(scopes, " ")
    }

    header = %{"alg" => "RS256", "typ" => "JWT", "kid" => thumbprint(jwk)}
    {_, token} = JOSE.JWS.compact(JOSE.JWT.sign(jwk, header, claims))
    token
  end

  defp verify_jwt(token) do
    with {:ok, kid} <- jwt_kid(token),
         %JOSE.JWK{} = jwk <- verification_jwk(kid),
         {true, %JOSE.JWT{fields: claims}, _} <- JOSE.JWT.verify_strict(jwk, ["RS256"], token),
         :ok <- check_claims(claims) do
      {:ok, %{user_id: claims["sub"], scopes: parse_scope(claims["scope"])}}
    else
      _ -> :error
    end
  end

  # The `kid` from the (as yet unverified) header, only to pick which key to
  # verify against; the signature is then checked with RS256 enforced, so a
  # forged header cannot downgrade the algorithm.
  defp jwt_kid(token) do
    with [header, _, _] <- String.split(token, "."),
         {:ok, json} <- Base.url_decode64(header, padding: false),
         {:ok, %{"kid" => kid}} <- Jason.decode(json) do
      {:ok, kid}
    else
      _ -> :error
    end
  end

  defp check_claims(claims) do
    now = System.system_time(:second)
    cfg = jwt_config()

    cond do
      not is_integer(claims["exp"]) or claims["exp"] <= now -> :error
      is_integer(claims["nbf"]) and claims["nbf"] > now -> :error
      claims["iss"] != cfg[:issuer] -> :error
      claims["aud"] != cfg[:audience] -> :error
      true -> :ok
    end
  end

  defp verification_jwk(kid) do
    case Enum.find(public_jwks(), fn {k, _jwk} -> k == kid end) do
      {^kid, jwk} -> jwk
      nil -> :error
    end
  end

  # The public keys to publish and to verify against: the signing key's public
  # half plus any rotated-out `extra_public_keys`, each under its thumbprint.
  defp public_jwks do
    signing =
      case jwt_config()[:signing_key] do
        nil -> []
        pem -> [public_entry(JOSE.JWK.from_pem(pem))]
      end

    extra = Enum.map(jwt_config()[:extra_public_keys] || [], &public_entry(JOSE.JWK.from_pem(&1)))

    signing ++ extra
  end

  defp public_entry(jwk) do
    public = JOSE.JWK.to_public(jwk)
    {thumbprint(public), public}
  end

  defp signing_jwk, do: JOSE.JWK.from_pem(jwt_config()[:signing_key])
  defp thumbprint(jwk), do: JOSE.JWK.thumbprint(jwk)
  defp jwt_config, do: Dwarpal.Config.get([:tokens, :jwt]) || []
  defp parse_scope(nil), do: []
  defp parse_scope(scope) when is_binary(scope), do: String.split(scope, " ", trim: true)

  defp build_opaque(%User{id: user_id}, kind, scopes, name, expires_at) do
    raw = @prefix <> Base.url_encode64(:crypto.strong_rand_bytes(@rand_size), padding: false)

    token =
      ApiToken.changeset(%ApiToken{user_id: user_id}, %{
        kind: kind,
        hashed_token: hash(raw),
        scopes: scopes,
        name: name,
        expires_at: expires_at
      })

    {raw, token}
  end

  defp fetch_opaque(raw, kind) do
    repo().one(
      from t in ApiToken,
        where: t.hashed_token == ^hash(raw) and t.kind == ^kind,
        preload: [:user]
    )
  end

  defp touch(%ApiToken{id: id}) do
    repo().update_all(from(t in ApiToken, where: t.id == ^id), set: [last_used_at: now()])
  end

  defp hash(raw), do: :crypto.hash(@hash_algorithm, raw)
  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
  defp expired?(%ApiToken{expires_at: at}), do: DateTime.compare(at, DateTime.utc_now()) != :gt

  defp access_expiry,
    do: DateTime.add(now(), Dwarpal.Config.get([:tokens, :access_ttl_minutes]) * 60, :second)

  defp refresh_expiry,
    do: DateTime.add(now(), Dwarpal.Settings.get("api_tokens.refresh_ttl_days") * 86_400, :second)

  defp personal_expiry(nil), do: DateTime.add(now(), 365 * 86_400, :second)

  defp personal_expiry(days) when is_integer(days),
    do: DateTime.add(now(), days * 86_400, :second)

  defp personal_expiry(days) when is_binary(days) do
    case Integer.parse(days) do
      {n, _} when n > 0 -> personal_expiry(n)
      _ -> personal_expiry(nil)
    end
  end

  defp normalize_scopes(["*"]), do: :all
  defp normalize_scopes(scopes) when is_list(scopes), do: MapSet.new(scopes)
end
