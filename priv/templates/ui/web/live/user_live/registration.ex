defmodule @@WEB_MODULE@@.UserLive.Registration do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.User

  def render(assigns) do
    ~H"""
    <@@WEB_MODULE@@.AuthComponents.auth_page flash={@flash} headline={gettext("Create your account.")}>
      <:bullet>{gettext("One account for the whole app")}</:bullet>
      <:bullet>{gettext("Passkeys and two-factor available from day one")}</:bullet>
      <:bullet>{gettext("Export or delete your data any time")}</:bullet>

      <.header>
        {gettext("Register for an account")}
        <:subtitle>
          {gettext("Already registered?")}
          <.link navigate={~p"/users/log-in"} class="font-semibold text-primary hover:underline">
            {gettext("Log in")}
          </.link>
        </:subtitle>
      </.header>

      <@@WEB_MODULE@@.AuthComponents.provider_buttons providers={@providers} />

      <.form for={@form} id="registration_form" phx-submit="save" phx-change="validate">
        <.input
          field={@form[:email]}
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
          autocomplete="new-password"
          required
        />
        <.button phx-disable-with={gettext("Creating account...")} variant="primary" class="w-full">
          {gettext("Create an account")}
        </.button>
      </.form>
    </@@WEB_MODULE@@.AuthComponents.auth_page>
    """
  end

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       providers: Dwarpal.OAuth.enabled_providers(),
       # Connect info can only be read while mounting.
       client_ip: Dwarpal.Auth.client_ip(get_connect_info(socket, :peer_data))
     )
     |> assign_form(Accounts.change_user_registration(%User{}, %{}))}
  end

  # `sign_up/3` applies the rate limit and the captcha, registers the person and
  # sends the email. With `sign_in: [registration: [quiet: true]]` it does not
  # say whether the address already has an account.
  def handle_event("save", %{"user" => user_params} = params, socket) do
    result =
      Accounts.sign_up(user_params, &url(~p"/users/confirm/#{&1}"),
        login_url_fun: &url(~p"/users/log-in/#{&1}"),
        ip: socket.assigns.client_ip,
        captcha: Dwarpal.Captcha.token(params)
      )

    case result do
      {:ok, email} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext(
             "An email was sent to %{email}, please follow the link in it to confirm your account.",
             email: email
           )
         )
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}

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

  def handle_event("validate", %{"user" => user_params}, socket) do
    changeset = Accounts.change_user_registration(%User{}, user_params)
    {:noreply, assign_form(socket, Map.put(changeset, :action, :validate))}
  end

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    assign(socket, form: to_form(changeset, as: "user"))
  end
end
