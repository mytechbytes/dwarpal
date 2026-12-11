defmodule @@WEB_MODULE@@.UserLive.Login do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Accounts

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-sm space-y-4">
        <div class="text-center">
          <.header>
            {gettext("Log in")}
            <:subtitle>
              {gettext("Don't have an account?")}
              <.link navigate={~p"/users/register"} class="font-semibold text-brand hover:underline">
                {gettext("Sign up")}
              </.link>
            </:subtitle>
          </.header>
        </div>

        <.form :let={f} for={@form} id="login_form_password" action={~p"/users/log-in"}>
          <.input
            readonly={!!(@current_scope && @current_scope.user)}
            field={f[:email]}
            type="email"
            label={gettext("Email")}
            autocomplete="username"
            spellcheck="false"
            required
            phx-mounted={JS.focus()}
          />
          <.input
            field={@form[:password]}
            type="password"
            label={gettext("Password")}
            autocomplete="current-password"
            spellcheck="false"
          />
          <.input field={f[:remember_me]} type="checkbox" label={gettext("Keep me logged in")} />
          <.button class="btn btn-primary w-full">{gettext("Log in")}</.button>
          <p class="mt-2 text-sm">
            <.link navigate={~p"/users/reset-password"} class="hover:underline">
              {gettext("Forgot your password?")}
            </.link>
          </p>
        </.form>

        <div class="divider">{gettext("or")}</div>

        <.form for={@form} id="login_form_magic" phx-submit="submit_magic">
          <.input
            field={@form[:email]}
            type="email"
            label={gettext("Email")}
            autocomplete="username"
            spellcheck="false"
            required
          />
          <.button class="btn btn-primary btn-soft w-full">
            {gettext("Email me a login link")}
          </.button>
        </.form>

        <@@WEB_MODULE@@.AuthComponents.provider_buttons providers={@providers} />
      </div>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    email = Phoenix.Flash.get(socket.assigns.flash, :email)

    {:ok,
     assign(socket,
       form: to_form(%{"email" => email}, as: "user"),
       providers: Dwarpal.OAuth.enabled_providers(),
       # Connect info can only be read while mounting.
       client_ip: Dwarpal.Auth.client_ip(get_connect_info(socket, :peer_data))
     )}
  end

  def handle_event("submit_magic", %{"user" => %{"email" => email}} = params, socket) do
    case Accounts.request_login_link(email, &url(~p"/users/log-in/#{&1}"),
           ip: socket.assigns.client_ip,
           captcha: Dwarpal.Captcha.token(params)
         ) do
      :ok ->
        # The same message either way, so it does not reveal who has an account.
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext(
             "If your email is in our system, you will receive instructions for logging in shortly."
           )
         )
         |> push_navigate(to: ~p"/users/log-in")}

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
