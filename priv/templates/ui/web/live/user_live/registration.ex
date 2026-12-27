defmodule @@WEB_MODULE@@.UserLive.Registration do
  use @@WEB_MODULE@@, :live_view

  require Logger

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.User
  import @@WEB_MODULE@@.UIComponents, only: [divider: 1]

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

      <@@WEB_MODULE@@.AuthComponents.provider_buttons providers={@providers} first />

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
          hint={password_hint()}
          required
        />
        <.button phx-disable-with={gettext("Creating account...")} variant="primary" class="w-full">
          {gettext("Create an account")}
        </.button>
        <%!-- Only an app without workspaces offers this: the same form, sent
              without a password, so the person signs in by a link. --%>
        <%= if @email_link? do %>
          <.divider>{gettext("or")}</.divider>
          <button
            type="submit"
            name="mode"
            value="link"
            formnovalidate
            id="register_by_link"
            class={[button_class("outline", "md"), "w-full"]}
          >
            <.icon name="hero-envelope" class="size-4 shrink-0" />
            {gettext("Email me a link instead")}
          </button>
        <% end %>
      </.form>
    </@@WEB_MODULE@@.AuthComponents.auth_page>
    """
  end

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       providers: Dwarpal.OAuth.enabled_providers(),
       email_link?:
         Dwarpal.Tenancy.current() == :none and
           Dwarpal.Config.get([:sign_in, :magic_link, :enabled]),
       # Connect info can only be read while mounting.
       client_ip: Dwarpal.Auth.client_ip(socket)
     )
     |> assign_form(Accounts.change_user_registration(%User{}, %{}))}
  end

  # `sign_up/3` applies the rate limit and the captcha, registers the person and
  # sends the email. With `sign_in: [registration: [quiet: true]]` it does not
  # say whether the address already has an account.
  def handle_event("save", %{"user" => user_params} = params, socket) do
    opts = [
      ip: socket.assigns.client_ip,
      captcha: Dwarpal.Captcha.token(params)
    ]

    {result, message} =
      if params["mode"] == "link" and socket.assigns.email_link? do
        {Accounts.sign_up_passwordless(
           Map.take(user_params, ["email"]),
           &url(~p"/users/log-in/#{&1}"),
           opts
         ),
         gettext("We sent a sign-in link to %{email}. Follow it to finish creating your account.",
           email: "%{email}"
         )}
      else
        {Accounts.sign_up(
           user_params,
           &url(~p"/users/confirm/#{&1}"),
           [login_url_fun: &url(~p"/users/log-in/#{&1}")] ++ opts
         ),
         gettext(
           "An email was sent to %{email}, please follow the link in it to confirm your account.",
           email: "%{email}"
         )}
      end

    case result do
      {:ok, email} ->
        {:noreply,
         socket
         |> put_flash(:info, String.replace(message, "%{email}", email))
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, :disabled} ->
        {:noreply, put_flash(socket, :error, gettext("That did not work."))}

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

      # The account was made; only the email did not go.
      {:error, reason} ->
        Logger.error("Dwarpal could not send an email: #{inspect(reason, limit: 8)}")

        {:noreply,
         socket
         |> put_flash(
           :error,
           gettext(
             "Your account was created, but we could not send the confirmation email. Ask for it again in a few minutes."
           )
         )
         |> push_navigate(to: ~p"/users/confirm")}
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
