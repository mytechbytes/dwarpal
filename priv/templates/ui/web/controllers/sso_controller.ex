defmodule @@WEB_MODULE@@.SsoController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Auth, Sso}

  # Enterprise SSO sign-in (ID-14). `start` is posted from the sign-in page with
  # an email; `callback` is where the identity provider returns. SSO is a strong
  # external factor, so it signs in directly (no second-factor prompt).
  def start(conn, %{"email" => email}) when is_binary(email) do
    case Sso.authorize(conn, email, url(~p"/sso/callback")) do
      {:ok, conn, url} ->
        redirect(conn, external: url)

      {:error, :no_sso} ->
        conn
        |> put_flash(:error, gettext("No single sign-on is set up for that email address."))
        |> redirect(to: ~p"/users/log-in")

      {:error, _reason} ->
        conn
        |> put_flash(:error, gettext("We could not start single sign-on. Please try again."))
        |> redirect(to: ~p"/users/log-in")
    end
  end

  def start(conn, _params), do: redirect(conn, to: ~p"/users/log-in")

  def callback(conn, params) do
    case Sso.callback(conn, params, url(~p"/sso/callback")) do
      {:ok, conn, user, _status} ->
        conn
        |> put_flash(:info, gettext("Welcome!"))
        |> Auth.log_in_user(user)

      {:error, conn, _reason} ->
        conn
        |> put_flash(:error, gettext("Single sign-on did not complete. Please try again."))
        |> redirect(to: ~p"/users/log-in")
    end
  end
end
