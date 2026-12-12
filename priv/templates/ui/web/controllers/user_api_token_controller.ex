defmodule @@WEB_MODULE@@.UserApiTokenController do
  @moduledoc """
  API token endpoints (AT-02): exchange credentials for an access/refresh pair,
  refresh the pair, and read the current user. Reached through the `:api`
  pipeline; `/me` also runs `:api_authenticated`, which reads the bearer token.
  """
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Accounts, ApiTokens, Auth}

  plug :require_api_tokens_enabled

  # Sign in with email + password and receive a token pair.
  def create(conn, %{"email" => email, "password" => password})
      when is_binary(email) and is_binary(password) do
    case Accounts.get_user_by_email_and_password(email, password) do
      %Accounts.User{} = user ->
        if Auth.two_factor_required?(user) do
          # Issuing a full-access token here would skip the second factor.
          send_error(conn, :forbidden, "two_factor_required")
        else
          conn
          |> put_status(:created)
          |> json(token_payload(ApiTokens.issue_pair(user)))
        end

      _ ->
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

  # The current bearer user.
  def me(conn, _params) do
    user = conn.assigns.current_scope.user
    json(conn, %{id: user.id, email: user.email, name: user.name})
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
