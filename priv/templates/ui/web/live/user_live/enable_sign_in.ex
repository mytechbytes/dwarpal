defmodule @@WEB_MODULE@@.UserLive.EnableSignIn do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Accounts

  def render(assigns) do
    ~H"""
    <@@WEB_MODULE@@.AuthComponents.auth_page
      flash={@flash}
      headline={gettext("One sign-in for every workspace you belong to.")}
    >
      <div class="space-y-4">
        <div>
          <.header>{gettext("Welcome %{email}", email: @name)}</.header>
        </div>
        <p class="text-sm text-ink-muted">
          {gettext("You will sign in with %{email}. Set a password after this step.",
            email: @email
          )}
        </p>

        <%!-- A button, not an automatic step: mail scanners that open links
              would otherwise use up the single-use link. --%>
        <.form for={%{}} id="enable_sign_in_form" action={~p"/users/enable-sign-in"} method="post">
          <input type="hidden" name="token" value={@token} />
          <.button variant="primary" class="w-full">{gettext("Turn on sign-in")}</.button>
        </.form>
      </div>
    </@@WEB_MODULE@@.AuthComponents.auth_page>
    """
  end

  def mount(%{"token" => token}, _session, socket) do
    case Accounts.get_sign_in_invitation(token) do
      {user, email} ->
        {:ok, assign(socket, name: user.name, email: email, token: token)}

      nil ->
        {:ok,
         socket
         |> put_flash(:error, gettext("The link is invalid or it has expired."))
         |> push_navigate(to: ~p"/users/log-in")}
    end
  end
end
