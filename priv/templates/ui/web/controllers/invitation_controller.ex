defmodule @@WEB_MODULE@@.InvitationController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Auth, Invitations, Scope, Workspaces}
  alias Dwarpal.Invitations.Invitation

  # The page the emailed link opens. It only says what the invitation is for;
  # nothing is accepted until the invitee acts.
  def show(conn, %{"token" => token}) do
    render_show(conn, token, Invitations.change_registration())
  end

  # A signed-in user with the invited, verified email accepts.
  def accept(conn, %{"token" => token}) do
    case conn.assigns.current_scope do
      %Scope{user: %{} = user} ->
        case Invitations.accept(user, token) do
          {:ok, membership} ->
            workspace = Workspaces.get_workspace(membership.workspace_id)

            conn
            |> put_flash(:info, gettext("You joined %{workspace}.", workspace: workspace.name))
            |> redirect(Dwarpal.Workspaces.Destination.to(Workspaces.link(workspace)))

          {:error, reason} ->
            conn |> put_flash(:error, message(reason)) |> redirect(to: ~p"/invitations/#{token}")
        end

      _visitor ->
        redirect(conn, to: ~p"/invitations/#{token}")
    end
  end

  # Someone with no account creates one from the invitation, then is signed in.
  def register(conn, %{"token" => token} = params) do
    case Invitations.register_and_accept(token, params["user"] || %{}) do
      {:ok, user, membership} ->
        workspace = Workspaces.get_workspace(membership.workspace_id)

        conn
        |> Auth.create_session(user)
        |> put_flash(:info, gettext("Welcome to %{workspace}.", workspace: workspace.name))
        |> redirect(Dwarpal.Workspaces.Destination.to(Workspaces.link(workspace)))

      {:error, %Ecto.Changeset{} = changeset} ->
        render_show(conn, token, %{changeset | action: :insert})

      {:error, reason} ->
        conn |> put_flash(:error, message(reason)) |> redirect(to: ~p"/invitations/#{token}")
    end
  end

  defp render_show(conn, token, changeset) do
    scope = conn.assigns.current_scope
    {invitation, state} = state(scope, Invitations.get_by_token(token))

    # A visitor who signs in from here comes back to this page afterwards.
    conn =
      if state in [:visitor_has_account, :visitor_new],
        do: put_session(conn, :user_return_to, ~p"/invitations/#{token}"),
        else: conn

    render(conn, :show,
      token: token,
      invitation: invitation,
      state: state,
      form: Phoenix.Component.to_form(changeset, as: "user"),
      providers: Dwarpal.OAuth.enabled_providers()
    )
  end

  defp state(_scope, :error), do: {nil, :not_found}

  defp state(scope, {:ok, %Invitation{} = invitation}) do
    state =
      case Invitation.status(invitation) do
        :pending -> pending_state(scope, invitation)
        closed -> closed
      end

    {invitation, state}
  end

  defp pending_state(%Scope{user: %{} = user}, invitation) do
    cond do
      not Dwarpal.Accounts.confirmed?(user) -> :unverified
      String.downcase(user.email) != String.downcase(invitation.email) -> :wrong_account
      true -> :can_accept
    end
  end

  defp pending_state(_visitor, invitation) do
    if Dwarpal.Accounts.get_user_by_email(invitation.email),
      do: :visitor_has_account,
      else: :visitor_new
  end

  defp message(:email_mismatch), do: gettext("This invitation is for a different email address.")
  defp message(:unconfirmed), do: gettext("Confirm your email address first.")
  defp message(:expired), do: gettext("This invitation has expired. Ask for a new one.")
  defp message(:revoked), do: gettext("This invitation was cancelled.")
  defp message(:accepted), do: gettext("This invitation was already used.")
  defp message(:already_member), do: gettext("You are already in this workspace.")

  defp message(:account_exists),
    do: gettext("That email already has an account. Log in to accept.")

  defp message(_), do: gettext("This invitation cannot be accepted.")
end
