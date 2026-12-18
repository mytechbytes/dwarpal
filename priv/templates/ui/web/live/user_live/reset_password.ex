defmodule @@WEB_MODULE@@.UserLive.ResetPassword do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Accounts

  def render(assigns) do
    ~H"""
    <@@WEB_MODULE@@.AuthComponents.auth_page
      flash={@flash}
      headline={gettext("Reset it and get back in.")}
    >
      <div class="space-y-4">
        <div>
          <.header>{gettext("Reset password")}</.header>
        </div>

        <.form
          for={@form}
          id="reset_password_form"
          phx-submit="reset_password"
          phx-change="validate"
        >
          <.input
            field={@form[:password]}
            type="password"
            label={gettext("New password")}
            autocomplete="new-password"
            hint={password_hint()}
            required
            phx-mounted={JS.focus()}
          />
          <.input
            field={@form[:password_confirmation]}
            type="password"
            label={gettext("Confirm new password")}
            autocomplete="new-password"
            required
          />
          <.button phx-disable-with={gettext("Resetting...")} variant="primary" class="w-full">
            {gettext("Reset password")}
          </.button>
        </.form>
      </div>
    </@@WEB_MODULE@@.AuthComponents.auth_page>
    """
  end

  def mount(%{"token" => token}, _session, socket) do
    if user = Accounts.get_user_by_reset_password_token(token) do
      {:ok,
       assign(socket, user: user, form: to_form(Accounts.change_user_password(user), as: "user"))}
    else
      {:ok,
       socket
       |> put_flash(:error, gettext("Reset password link is invalid or it has expired."))
       |> push_navigate(to: ~p"/users/reset-password")}
    end
  end

  def handle_event("reset_password", %{"user" => user_params}, socket) do
    case Accounts.reset_user_password(socket.assigns.user, user_params) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Password reset successfully."))
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, changeset} ->
        {:noreply,
         assign(socket, form: to_form(Map.put(changeset, :action, :insert), as: "user"))}
    end
  end

  def handle_event("validate", %{"user" => user_params}, socket) do
    changeset = Accounts.change_user_password(socket.assigns.user, user_params)
    {:noreply, assign(socket, form: to_form(Map.put(changeset, :action, :validate), as: "user"))}
  end
end
