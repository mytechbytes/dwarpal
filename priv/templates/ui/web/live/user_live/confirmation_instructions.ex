defmodule @@WEB_MODULE@@.UserLive.ConfirmationInstructions do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Accounts

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-sm">
        <div class="text-center">
          <.header>
            {gettext("Resend confirmation instructions")}
            <:subtitle>{gettext("We will email you a new link.")}</:subtitle>
          </.header>
        </div>

        <.form for={@form} id="resend_confirmation_form" phx-submit="send_instructions">
          <.input
            field={@form[:email]}
            type="email"
            label={gettext("Email")}
            required
            phx-mounted={JS.focus()}
          />
          <.button phx-disable-with={gettext("Sending...")} variant="primary" class="w-full">
            {gettext("Resend confirmation instructions")}
          </.button>
        </.form>
      </div>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    {:ok, assign(socket, form: to_form(%{}, as: "user"))}
  end

  def handle_event("send_instructions", %{"user" => %{"email" => email}}, socket) do
    with user when not is_nil(user) <- Accounts.get_user_by_email(email),
         false <- Accounts.confirmed?(user) do
      Accounts.deliver_user_confirmation_instructions(user, &url(~p"/users/confirm/#{&1}"))
    end

    {:noreply,
     socket
     |> put_flash(
       :info,
       gettext(
         "If your email is in our system and not yet confirmed, you will receive instructions shortly."
       )
     )
     |> redirect(to: ~p"/")}
  end
end
