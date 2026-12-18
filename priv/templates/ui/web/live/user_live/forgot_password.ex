defmodule @@WEB_MODULE@@.UserLive.ForgotPassword do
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
          <.header>
            {gettext("Forgot your password?")}
            <:subtitle>{gettext("We will send a password reset link to your inbox.")}</:subtitle>
          </.header>
        </div>

        <.form for={@form} id="reset_password_form" phx-submit="send_email">
          <.input
            field={@form[:email]}
            type="email"
            label={gettext("Email")}
            required
            phx-mounted={JS.focus()}
          />
          <.button phx-disable-with={gettext("Sending...")} variant="primary" class="w-full">
            {gettext("Send password reset instructions")}
          </.button>
        </.form>
        <p class="mt-4 text-center text-sm">
          <.link navigate={~p"/users/log-in"} class="hover:underline">
            {gettext("Back to log in")}
          </.link>
        </p>
      </div>
    </@@WEB_MODULE@@.AuthComponents.auth_page>
    """
  end

  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       form: to_form(%{}, as: "user"),
       # Connect info can only be read while mounting.
       client_ip: Dwarpal.Auth.client_ip(get_connect_info(socket, :peer_data))
     )}
  end

  def handle_event("send_email", %{"user" => %{"email" => email}} = params, socket) do
    case Accounts.request_password_reset(email, &url(~p"/users/reset-password/#{&1}"),
           ip: socket.assigns.client_ip,
           captcha: Dwarpal.Captcha.token(params)
         ) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext(
             "If your email is in our system, you will receive instructions to reset your password shortly."
           )
         )
         |> redirect(to: ~p"/")}

      {:error, :captcha} ->
        {:noreply, put_flash(socket, :error, gettext("Please complete the check and try again."))}

      {:error, {:rate_limited, seconds}} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Too many requests. Try again in %{seconds} seconds.", seconds: seconds)
         )}
    end
  end
end
