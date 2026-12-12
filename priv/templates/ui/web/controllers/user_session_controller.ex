defmodule @@WEB_MODULE@@.UserSessionController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Accounts, Auth}

  # Sign in with a magic link token.
  def create(conn, %{"user" => %{"token" => token} = user_params}) do
    case Accounts.login_user_by_magic_link(token) do
      {:ok, {user, revoked_tokens}} ->
        Auth.disconnect_sessions(revoked_tokens)
        log_in_or_challenge(conn, user, user_params)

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
        log_in_or_challenge(conn, user, user_params)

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

  # Finishes sign-in, or holds it for the second factor (ID-12) when the account
  # has two-factor on. Shared by the password and magic-link paths.
  defp log_in_or_challenge(conn, user, params) do
    if Auth.two_factor_required?(conn, user) do
      conn
      |> Auth.start_two_factor(user, params)
      |> redirect(to: ~p"/users/two-factor")
    else
      conn
      |> put_flash(:info, gettext("Welcome back!"))
      |> Auth.log_in_user(user, params)
    end
  end

  # Show the second-factor challenge (ID-12). Reached only part-way through
  # sign-in: the account's password was right but it has two-factor on.
  def two_factor(conn, _params) do
    if Auth.pending_two_factor_user(conn) do
      render(conn, :two_factor)
    else
      redirect(conn, to: ~p"/users/log-in")
    end
  end

  # Check the TOTP or recovery code and finish signing in.
  def verify_two_factor(conn, %{"two_factor" => %{"code" => code} = params}) do
    case Auth.pending_two_factor_user(conn) do
      nil ->
        redirect(conn, to: ~p"/users/log-in")

      user ->
        case Dwarpal.TwoFactor.verify(user, code) do
          :ok ->
            conn
            |> maybe_trust_device(user, params)
            |> put_flash(:info, gettext("Welcome back!"))
            |> Auth.complete_two_factor()

          :error ->
            conn
            |> put_flash(:error, gettext("That code is not valid. Try again."))
            |> render(:two_factor)
        end
    end
  end

  defp maybe_trust_device(conn, user, %{"remember_device" => "true"}),
    do: Auth.trust_device(conn, user)

  defp maybe_trust_device(conn, _user, _params), do: conn

  def delete(conn, params) do
    conn
    |> put_flash(:info, gettext("Logged out successfully."))
    |> Auth.log_out_user(all_devices: params["all"] == "true")
  end
end
