defmodule @@WEB_MODULE@@.UserSessionController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Accounts, Auth}

  # Sign in with a magic link token.
  def create(conn, %{"user" => %{"token" => token} = user_params}) do
    case Accounts.login_user_by_magic_link(token) do
      {:ok, {user, revoked_tokens}} ->
        Auth.disconnect_sessions(revoked_tokens)

        conn
        |> put_flash(:info, gettext("Welcome back!"))
        |> Auth.log_in_user(user, user_params)

      {:error, _} ->
        conn
        |> put_flash(:error, gettext("The link is invalid or it has expired."))
        |> redirect(to: ~p"/users/log-in")
    end
  end

  # Sign in with email and password. Rate limits, the lock after repeated
  # failures, the audit log and telemetry all happen inside `authenticate/3`.
  def create(conn, %{"user" => %{"email" => email, "password" => password} = user_params}) do
    case Accounts.authenticate(email, password,
           ip: Auth.client_ip(conn),
           captcha: Dwarpal.Captcha.token(conn.params)
         ) do
      {:ok, user} ->
        conn
        |> put_flash(:info, gettext("Welcome back!"))
        |> Auth.log_in_user(user, user_params)

      {:error, :captcha} ->
        conn
        |> put_flash(:error, gettext("Please complete the check and try again."))
        |> put_flash(:email, String.slice(email, 0, 160))
        |> redirect(to: ~p"/users/log-in")

      {:error, {:rate_limited, seconds}} ->
        conn
        |> put_flash(:error, "Too many attempts. Try again in #{seconds} seconds.")
        |> put_flash(:email, String.slice(email, 0, 160))
        |> redirect(to: ~p"/users/log-in")

      {:error, _invalid_or_locked} ->
        # The message does not say whether the email exists or is locked. A
        # locked account is told by email.
        conn
        |> put_flash(:error, gettext("Invalid email or password"))
        |> put_flash(:email, String.slice(email, 0, 160))
        |> redirect(to: ~p"/users/log-in")
    end
  end

  def delete(conn, params) do
    conn
    |> put_flash(:info, gettext("Logged out successfully."))
    |> Auth.log_out_user(all_devices: params["all"] == "true")
  end
end
