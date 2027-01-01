defmodule @@WEB_MODULE@@.EnableSignInController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Accounts, Auth, Sso}

  # The button on the emailed link's page: the address becomes theirs, and they
  # are signed in and taken to set a password.
  def create(conn, %{"token" => token}) do
    case Accounts.enable_sign_in(token) do
      {:ok, user} ->
        if Sso.enforced_for?(user.email) do
          conn
          |> put_flash(:info, gettext("Sign-in is on. Use your organisation's single sign-on."))
          |> redirect(to: ~p"/users/log-in")
        else
          conn
          |> put_flash(:info, gettext("Sign-in is on. Set a password so you can come back."))
          |> put_session(:user_return_to, ~p"/users/settings/security")
          |> Auth.log_in_user(user)
        end

      {:error, reason} ->
        conn
        |> put_flash(:error, message(reason))
        |> redirect(to: ~p"/users/log-in")
    end
  end

  defp message(:email_taken),
    do: gettext("That email already has an account. Ask for an invitation instead.")

  defp message(_), do: gettext("The link is invalid or it has expired.")
end
