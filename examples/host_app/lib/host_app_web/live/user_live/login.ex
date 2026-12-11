defmodule HostAppWeb.UserLive.Login do
  use HostAppWeb, :live_view

  alias Dwarpal.Accounts

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-sm space-y-4">
        <.header class="text-center">
          Log in
          <:subtitle>
            Don't have an account?
            <.link navigate={~p"/users/register"} class="font-semibold text-brand hover:underline">
              Sign up
            </.link>
            for an account now.
          </:subtitle>
        </.header>

        <.form :let={f} for={@form} id="login_form_password" action={~p"/users/log-in"}>
          <.input
            readonly={!!@current_scope}
            field={f[:email]}
            type="email"
            label="Email"
            autocomplete="username"
            spellcheck="false"
            required
            phx-mounted={JS.focus()}
          />
          <.input
            field={@form[:password]}
            type="password"
            label="Password"
            autocomplete="current-password"
            spellcheck="false"
          />
          <.input field={f[:remember_me]} type="checkbox" label="Keep me logged in" />
          <.button class="btn btn-primary w-full">Log in</.button>
          <p class="mt-2 text-sm">
            <.link navigate={~p"/users/reset-password"} class="hover:underline">
              Forgot your password?
            </.link>
          </p>
        </.form>

        <div class="divider">or</div>

        <.form for={@form} id="login_form_magic" phx-submit="submit_magic">
          <.input
            field={@form[:email]}
            type="email"
            label="Email"
            autocomplete="username"
            spellcheck="false"
            required
          />
          <.button class="btn btn-primary btn-soft w-full">Email me a login link</.button>
        </.form>

        <HostAppWeb.AuthComponents.provider_buttons providers={@providers} />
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

  def handle_event("submit_magic", %{"user" => %{"email" => email}}, socket) do
    case Accounts.request_login_link(email, &url(~p"/users/log-in/#{&1}"),
           ip: socket.assigns.client_ip
         ) do
      :ok ->
        # The same message either way, so it does not reveal who has an account.
        {:noreply,
         socket
         |> put_flash(
           :info,
           "If your email is in our system, you will receive instructions for logging in shortly."
         )
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, {:rate_limited, seconds}} ->
        {:noreply,
         put_flash(socket, :error, "Too many requests. Try again in #{seconds} seconds.")}
    end
  end
end
