defmodule @@WEB_MODULE@@.UserSettingsController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Accounts, Auth}

  import Dwarpal.Reauth, only: [require_recent_auth: 2]

  plug(:require_recent_auth, [builtin: true] when action == :request_deletion)

  def update_password(conn, %{"current_password" => current_password, "user" => user_params}) do
    user = conn.assigns.current_scope.user

    case Accounts.update_user_password(user, current_password, user_params) do
      {:ok, {user, revoked_tokens}} ->
        # Changing the password ends every session, this one included, so
        # sign in again here.
        Auth.disconnect_sessions(revoked_tokens)

        conn
        |> put_flash(:info, gettext("Password updated successfully."))
        |> put_session(:user_return_to, ~p"/users/settings")
        |> Auth.log_in_user(user)

      {:error, changeset} ->
        conn
        |> put_flash(
          :error,
          gettext("Could not update the password: %{error}", error: first_error(changeset))
        )
        |> redirect(to: ~p"/users/settings")
    end
  end

  # Account data export (ID-16): a JSON download of the user's personal data.
  def export(conn, _params) do
    if Dwarpal.Settings.enabled?("account.export_enabled") do
      data = Accounts.export_user_data(conn.assigns.current_scope.user)

      conn
      |> put_resp_content_type("application/json")
      |> put_resp_header("content-disposition", ~s(attachment; filename="account-data.json"))
      |> send_resp(200, Jason.encode!(data, pretty: true))
    else
      conn
      |> put_flash(:error, gettext("Data export is not available."))
      |> redirect(to: ~p"/users/settings")
    end
  end

  # Schedule account deletion (ID-16). Signs the user out everywhere; they can
  # sign back in during the grace window to cancel.
  def request_deletion(conn, _params) do
    if Dwarpal.Settings.enabled?("account.deletion_enabled") do
      {:ok, _user, revoked} = Accounts.request_account_deletion(conn.assigns.current_scope.user)
      Auth.disconnect_sessions(revoked)

      conn
      |> put_flash(
        :info,
        gettext("Your account is scheduled for deletion. Sign back in to cancel.")
      )
      |> redirect(to: ~p"/users/log-in")
    else
      conn
      |> put_flash(:error, gettext("Account deletion is not available."))
      |> redirect(to: ~p"/users/settings")
    end
  end

  def cancel_deletion(conn, _params) do
    {:ok, _user} = Accounts.cancel_account_deletion(conn.assigns.current_scope.user)

    conn
    |> put_flash(:info, gettext("Your account will no longer be deleted."))
    |> redirect(to: ~p"/users/settings")
  end

  def confirm_email(conn, %{"token" => token}) do
    case Accounts.update_user_email(conn.assigns.current_scope.user, token) do
      {:ok, _user} ->
        conn
        |> put_flash(:info, gettext("Email changed successfully."))
        |> redirect(to: ~p"/users/settings")

      :error ->
        conn
        |> put_flash(:error, gettext("The email change link is invalid or it has expired."))
        |> redirect(to: ~p"/users/settings")
    end
  end

  defp first_error(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {message, _opts} -> message end)
    |> Enum.flat_map(fn {field, messages} -> Enum.map(messages, &"#{field} #{&1}") end)
    |> List.first("unknown error")
  end
end
