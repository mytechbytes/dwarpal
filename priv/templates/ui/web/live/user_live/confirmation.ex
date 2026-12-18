defmodule @@WEB_MODULE@@.UserLive.Confirmation do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Accounts

  def render(assigns) do
    ~H"""
    <@@WEB_MODULE@@.AuthComponents.auth_page
      flash={@flash}
      headline={gettext("One quick step to confirm your email.")}
    >
      <div class="space-y-4">
        <div>
          <.header>{gettext("Confirm your account")}</.header>
        </div>

        <%!-- Confirming needs a click, so mail scanners cannot use up the link. --%>
        <.button id="confirm_button" phx-click="confirm" variant="primary" class="w-full">
          {gettext("Confirm my account")}
        </.button>
      </div>
    </@@WEB_MODULE@@.AuthComponents.auth_page>
    """
  end

  def mount(%{"token" => token}, _session, socket) do
    {:ok, assign(socket, token: token)}
  end

  def handle_event("confirm", _params, socket) do
    # Being signed in as the account keeps its provider identities; see
    # Dwarpal.Accounts.confirm_user/2.
    signed_in_user = socket.assigns.current_scope.user

    case Accounts.confirm_user(socket.assigns.token, signed_in_user: signed_in_user) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Your account was confirmed."))
         |> push_navigate(to: ~p"/users/log-in")}

      :error ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("The confirmation link is invalid or it has expired."))
         |> redirect(to: ~p"/")}
    end
  end
end
