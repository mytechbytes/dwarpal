defmodule HostAppWeb.UserSessionController do
  use HostAppWeb, :controller

  alias Dwarpal.{Accounts, Auth}

  # Sign in with a magic link token.
  def create(conn, %{"user" => %{"token" => token} = user_params}) do
    case Accounts.login_user_by_magic_link(token) do
      {:ok, {user, revoked_tokens}} ->
        Auth.disconnect_sessions(revoked_tokens)

        conn
        |> put_flash(:info, "Welcome back!")
        |> Auth.log_in_user(user, user_params)

      {:error, _} ->
        conn
        |> put_flash(:error, "The link is invalid or it has expired.")
        |> redirect(to: ~p"/users/log-in")
    end
  end

  # Sign in with email and password.
  def create(conn, %{"user" => %{"email" => email, "password" => password} = user_params}) do
    if user = Accounts.get_user_by_email_and_password(email, password) do
      conn
      |> put_flash(:info, "Welcome back!")
      |> Auth.log_in_user(user, user_params)
    else
      # The message does not say whether the email exists.
      conn
      |> put_flash(:error, "Invalid email or password")
      |> put_flash(:email, String.slice(email, 0, 160))
      |> redirect(to: ~p"/users/log-in")
    end
  end

  def delete(conn, params) do
    conn
    |> put_flash(:info, "Logged out successfully.")
    |> Auth.log_out_user(all_devices: params["all"] == "true")
  end
end
