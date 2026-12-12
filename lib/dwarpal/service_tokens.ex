defmodule Dwarpal.ServiceTokens do
  @moduledoc """
  Service tokens for server-to-server calls (TK-02) — the Python/FastAPI worker
  case.

  A service token identifies a *service*, not a user. It is opaque (prefix
  `dws_`), stored only as a SHA-256 hash, carries its own scopes, and may be
  non-expiring. It is used directly as the `Authorization: Bearer` credential;
  an accepting pipeline (`Dwarpal.Auth.fetch_api_token/2`) then carries the
  service on the request scope (`Dwarpal.Scope.service`).

  Service tokens are provisioned on the server, not self-service: see
  `mix dwarpal.service_token`. The feature stays off until `token_signing_secret`
  is set and `service_tokens.enabled` is on (`enabled?/0`). Raw values are
  returned once, at creation, and never stored.
  """
  import Ecto.Query, warn: false

  alias Dwarpal.Audit
  alias Dwarpal.ServiceToken

  @prefix "dws_"
  @rand_size 32
  @hash_algorithm :sha256

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc "True when service tokens are on and the signing secret is set."
  @spec enabled?() :: boolean()
  def enabled?, do: Dwarpal.Settings.enabled?("service_tokens.enabled")

  @doc """
  Creates a service token named `name`. `attrs` may carry `scopes` (a list of
  strings) and `expires_in_days` (a positive integer; omitted or `nil` means the
  token never expires). Returns `{:ok, {token, raw}}` with the raw value shown
  once, or `{:error, changeset}`.
  """
  @spec create_token(String.t(), map()) ::
          {:ok, {ServiceToken.t(), String.t()}} | {:error, Ecto.Changeset.t()}
  def create_token(name, attrs \\ %{}) when is_binary(name) do
    scopes = attrs[:scopes] || attrs["scopes"] || []
    days = attrs[:expires_in_days] || attrs["expires_in_days"]
    raw = @prefix <> Base.url_encode64(:crypto.strong_rand_bytes(@rand_size), padding: false)

    changeset =
      ServiceToken.changeset(%ServiceToken{}, %{
        name: name,
        hashed_token: hash(raw),
        scopes: scopes,
        expires_at: expiry(days)
      })

    case repo().insert(changeset) do
      {:ok, token} ->
        Audit.log("service_token.created", metadata: %{"name" => name})
        {:ok, {token, raw}}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  @doc "Lists all service tokens, newest first."
  @spec list_tokens() :: [ServiceToken.t()]
  def list_tokens do
    repo().all(from t in ServiceToken, order_by: [desc: t.inserted_at])
  end

  @doc """
  Revokes a service token by id. Returns `{:ok, token}` or `:error` when the id
  is unknown.
  """
  @spec revoke_token(String.t()) :: {:ok, ServiceToken.t()} | :error
  def revoke_token(token_id) do
    with {:ok, uuid} <- Ecto.UUID.cast(token_id),
         %ServiceToken{} = token <- repo().get(ServiceToken, uuid),
         {:ok, token} <- repo().delete(token) do
      Audit.log("service_token.revoked", metadata: %{"name" => token.name})
      {:ok, token}
    else
      _ -> :error
    end
  end

  @doc """
  Authenticates a raw bearer value as a service token (prefix `dws_`) by hash
  lookup. Returns `{:ok, service_token, scopes}` where `scopes` is a `MapSet` or
  `:all`, or `:error` when the token is unknown or expired. Touches
  `last_used_at`.
  """
  @spec authenticate(String.t()) :: {:ok, ServiceToken.t(), MapSet.t() | :all} | :error
  def authenticate(@prefix <> _ = raw) do
    with %ServiceToken{} = token <-
           repo().one(from t in ServiceToken, where: t.hashed_token == ^hash(raw)),
         false <- expired?(token) do
      touch(token)
      {:ok, token, normalize_scopes(token.scopes)}
    else
      _ -> :error
    end
  end

  def authenticate(_raw), do: :error

  ## Helpers

  defp touch(%ServiceToken{id: id}) do
    repo().update_all(from(t in ServiceToken, where: t.id == ^id), set: [last_used_at: now()])
  end

  defp hash(raw), do: :crypto.hash(@hash_algorithm, raw)
  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp expired?(%ServiceToken{expires_at: nil}), do: false

  defp expired?(%ServiceToken{expires_at: at}),
    do: DateTime.compare(at, DateTime.utc_now()) != :gt

  defp expiry(nil), do: nil

  defp expiry(days) when is_integer(days) and days > 0,
    do: DateTime.add(now(), days * 86_400, :second)

  defp expiry(days) when is_binary(days) do
    case Integer.parse(days) do
      {n, _} when n > 0 -> expiry(n)
      _ -> nil
    end
  end

  defp normalize_scopes(["*"]), do: :all
  defp normalize_scopes(scopes) when is_list(scopes), do: MapSet.new(scopes)
end
