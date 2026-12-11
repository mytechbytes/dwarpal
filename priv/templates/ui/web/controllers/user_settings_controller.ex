defmodule @@WEB_MODULE@@.UserSettingsController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Accounts, Auth}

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
