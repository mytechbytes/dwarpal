defmodule HostAppWeb.UserLive.ForgotPassword do
  use HostAppWeb, :live_view

  alias Dwarpal.Accounts

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-sm">
        <.header class="text-center">
          Forgot your password?
          <:subtitle>We will send a password reset link to your inbox.</:subtitle>
        </.header>

        <.form for={@form} id="reset_password_form" phx-submit="send_email">
          <.input field={@form[:email]} type="email" label="Email" required phx-mounted={JS.focus()} />
          <.button phx-disable-with="Sending..." class="btn btn-primary w-full">
            Send password reset instructions
          </.button>
        </.form>
        <p class="mt-4 text-center text-sm">
          <.link navigate={~p"/users/log-in"} class="hover:underline">Back to log in</.link>
        </p>
      </div>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    {:ok, assign(socket, form: to_form(%{}, as: "user"))}
  end

  def handle_event("send_email", %{"user" => %{"email" => email}}, socket) do
    if user = Accounts.get_user_by_email(email) do
      Accounts.deliver_user_reset_password_instructions(
        user,
        &url(~p"/users/reset-password/#{&1}")
      )
    end

    {:noreply,
     socket
     |> put_flash(
       :info,
       "If your email is in our system, you will receive instructions to reset your password shortly."
     )
     |> redirect(to: ~p"/")}
  end
end
