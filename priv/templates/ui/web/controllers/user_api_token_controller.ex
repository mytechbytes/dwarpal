defmodule @@WEB_MODULE@@.UserApiTokenController do
  @moduledoc """
  API token endpoints (AT-02): exchange credentials for an access/refresh pair,
  refresh the pair, and read the current principal. Reached through the `:api`
  pipeline; `/me` also runs `:api_authenticated`, which reads the bearer token —
  a user token or a service token (TK-02).
  """
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Accounts, ApiTokens, Auth}

  plug(:require_api_tokens_enabled)

  # Sign in with email + password and receive a token pair.
  def create(conn, %{"email" => email, "password" => password})
      when is_binary(email) and is_binary(password) do
    case Accounts.authenticate(email, password, ip: Auth.client_ip(conn)) do
      {:ok, user} ->
        if Auth.two_factor_required?(user) do
          # Issuing a full-access token here would skip the second factor.
          send_error(conn, :forbidden, "two_factor_required")
        else
          conn
          |> put_status(:created)
          |> json(token_payload(ApiTokens.issue_pair(user)))
        end

      {:error, {:rate_limited, seconds}} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(seconds))
        |> send_error(:too_many_requests, "rate_limited")

      # One answer for everything else, so it does not say whether the account
      # exists, is locked or suspended, or must use single sign-on.
      {:error, _} ->
        send_error(conn, :unauthorized, "invalid_credentials")
    end
  end

  def create(conn, _params),
    do: send_error(conn, :bad_request, "email and password are required")

  # Exchange a refresh token for a new pair (the old one is rotated out).
  def refresh(conn, %{"refresh" => raw}) when is_binary(raw) do
    case ApiTokens.refresh(raw) do
      {:ok, pair} -> json(conn, token_payload(pair))
      :error -> send_error(conn, :unauthorized, "invalid_refresh_token")
    end
  end

  def refresh(conn, _params), do: send_error(conn, :bad_request, "refresh is required")

  # The current principal — a user or a service (TK-02).
  def me(conn, _params) do
    case conn.assigns.current_scope do
      %{user: %Accounts.User{} = user} ->
        json(conn, %{type: "user", id: user.id, email: user.email, name: user.name})

      %{service: %Dwarpal.ServiceToken{} = service} ->
        json(conn, %{type: "service", id: service.id, name: service.name})
    end
  end

  # The JSON Web Key Set for verifying RS256 access tokens (TK-03). Public — no
  # bearer needed — so clients and gateways can fetch the public keys.
  def jwks(conn, _params) do
    json(conn, ApiTokens.jwks())
  end

  defp token_payload(pair) do
    %{
      access_token: pair.access,
      refresh_token: pair.refresh,
      token_type: "bearer",
      access_expires_at: pair.access_expires_at
    }
  end

  defp send_error(conn, status, message) do
    conn |> put_status(status) |> json(%{error: message})
  end

  defp require_api_tokens_enabled(conn, _opts) do
    if ApiTokens.enabled?() do
      conn
    else
      conn |> put_status(:not_found) |> json(%{error: "not_found"}) |> halt()
    end
  end
end
