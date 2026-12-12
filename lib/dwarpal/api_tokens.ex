defmodule Dwarpal.ApiTokens do
  @moduledoc """
  API tokens for non-browser clients (AT-02, TK-01).

  Three token types:

    * **Access** — a short-lived, signed token (`Plug.Crypto`, HMAC with
      `token_signing_secret`) carrying the user id and scopes. Verified with no
      database hit, so it cannot be revoked before it expires
      (`tokens.access_ttl_minutes`). Minted at sign-in and on refresh; carries
      full user access.
    * **Refresh** — a long-lived, opaque token stored as a SHA-256 hash
      (`tokens.refresh_ttl_days`). `refresh/1` exchanges it for a new pair and
      rotates it, so a leaked refresh token is good only until first reuse.
    * **Personal** — a user-created opaque token (TK-01), stored hashed, used
      directly as the bearer credential, with its own name, scopes and expiry.

  The feature stays off until `token_signing_secret` is set and
  `api_tokens.enabled` is on (`enabled?/0`). Raw token values are returned once,
  at creation, and never stored.
  """
  import Ecto.Query, warn: false

  alias Dwarpal.Accounts.{ApiToken, User}
  alias Dwarpal.Audit

  @access_salt "dwarpal/api/access"
  @prefix "dwp_"
  @rand_size 32
  @hash_algorithm :sha256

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
  def issue_pair(%User{} = user) do
    {raw_refresh, token} = build_opaque(user, "refresh", [], nil, refresh_expiry())
    repo().insert!(token)

    %{
      access: sign_access(user.id, ["*"]),
      refresh: raw_refresh,
      access_expires_at: access_expiry()
    }
  end

  @doc """
  Exchanges a refresh token for a new pair, rotating it (the old refresh token
  is deleted). Returns `{:ok, pair}` or `:error` when the token is unknown,
  expired or not a refresh token.
  """
  @spec refresh(String.t()) :: {:ok, map()} | :error
  def refresh(raw) when is_binary(raw) do
    with %ApiToken{kind: "refresh", user: %User{} = user} = token <- fetch_opaque(raw, "refresh"),
         false <- expired?(token) do
      repo().delete!(token)
      {:ok, issue_pair(user)}
    else
      _ -> :error
    end
  end

  @doc "Verifies a signed access token. Returns `{:ok, %{user_id:, scopes:}}` or `:error`."
  @spec verify_access(String.t()) :: {:ok, %{user_id: binary(), scopes: [String.t()]}} | :error
  def verify_access(token) when is_binary(token) do
    max_age = Dwarpal.Config.get([:tokens, :access_ttl_minutes]) * 60

    case Plug.Crypto.verify(secret(), @access_salt, token, max_age: max_age) do
      {:ok, %{"uid" => uid, "scopes" => scopes}} -> {:ok, %{user_id: uid, scopes: scopes}}
      _ -> :error
    end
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

    case repo().insert(token) do
      {:ok, token} ->
        Audit.log("api_token.created", actor: user)
        {:ok, {token, raw}}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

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
         false <- expired?(token) do
      touch(token)
      {:ok, user, normalize_scopes(token.scopes)}
    else
      _ -> :error
    end
  end

  def authenticate(raw) when is_binary(raw) do
    with {:ok, %{user_id: uid, scopes: scopes}} <- verify_access(raw),
         %User{} = user <- repo().get(User, uid) do
      {:ok, user, normalize_scopes(scopes)}
    else
      _ -> :error
    end
  end

  ## Helpers

  defp sign_access(uid, scopes) do
    Plug.Crypto.sign(secret(), @access_salt, %{"uid" => uid, "scopes" => scopes})
  end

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
