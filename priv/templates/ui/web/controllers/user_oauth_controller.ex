defmodule @@WEB_MODULE@@.UserOAuthController do
  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Accounts, Auth, OAuth}

  @names %{google: "Google", microsoft: "Microsoft"}

  def request(conn, %{"provider" => provider} = params) do
    intent = if params["intent"] == "link", do: :link, else: :sign_in

    with :ok <- check_signed_in_for_link(conn, intent),
         {:ok, conn, url} <-
           OAuth.authorize(conn, provider, callback_url(provider), intent: intent) do
      redirect(conn, external: url)
    else
      {:error, :not_signed_in} -> failure(conn, :not_signed_in, nil)
      {:error, reason} -> failure(conn, reason, nil)
    end
  end

  def callback(conn, %{"provider" => provider} = params) do
    case OAuth.callback(conn, provider, params, callback_url(provider)) do
      {conn, {:signed_in, user, status}} ->
        maybe_send_confirmation(user, status)

        # When the account has two-factor on, hold sign-in and ask for the code.
        # The pending provider link stays in the session and is applied once the
        # session is created after the code checks out.
        if Auth.two_factor_required?(conn, user) do
          conn
          |> Auth.start_two_factor(user)
          |> redirect(to: ~p"/users/two-factor")
        else
          conn
          |> put_flash(
            :info,
            if(status == :created, do: gettext("Welcome!"), else: gettext("Welcome back!"))
          )
          |> Auth.log_in_user(user)
        end

      {conn, {:needs_link, email}} ->
        conn
        |> put_flash(
          :info,
          gettext(
            "An account for %{email} already exists. Log in to it and your account will be linked.",
            email: email
          )
        )
        |> put_flash(:email, email)
        |> redirect(to: ~p"/users/log-in")

      {conn, {:linked, provider}} ->
        conn
        |> put_flash(:info, "#{name(provider)} account linked.")
        |> redirect(to: ~p"/users/settings")

      {conn, {:error, reason}} ->
        failure(conn, reason, provider)
    end
  end

  defp check_signed_in_for_link(_conn, :sign_in), do: :ok

  defp check_signed_in_for_link(%{assigns: %{current_scope: %{user: %{}}}}, :link), do: :ok
  defp check_signed_in_for_link(_conn, :link), do: {:error, :not_signed_in}

  # Provider-created accounts whose email is not verified need the usual
  # confirmation email.
  defp maybe_send_confirmation(user, :created) do
    unless Accounts.confirmed?(user) do
      Accounts.deliver_user_confirmation_instructions(user, &url(~p"/users/confirm/#{&1}"))
    end

    :ok
  end

  defp maybe_send_confirmation(_user, _status), do: :ok

  defp failure(conn, reason, _provider) do
    signed_in? = match?(%{current_scope: %{user: %{}}}, conn.assigns)
    destination = if signed_in?, do: ~p"/users/settings", else: ~p"/users/log-in"

    conn
    |> put_flash(:error, message(reason))
    |> redirect(to: destination)
  end

  defp message(:provider_disabled), do: gettext("That sign-in method is not available.")
  defp message(:not_signed_in), do: gettext("Log in first to link an account.")

  defp message(:no_email),
    do: gettext("The provider did not share an email address, so we cannot create an account.")

  defp message(:identity_taken), do: gettext("That account is already linked to another user.")

  defp message(:already_linked),
    do: gettext("You already linked an account from that provider.")

  defp message(:invalid_session),
    do: gettext("The sign-in took too long or was started elsewhere. Please try again.")

  defp message(_),
    do: gettext("We could not sign you in with that provider. Please try again.")

  defp callback_url(provider), do: url(~p"/auth/#{provider}/callback")

  defp name(provider), do: Map.get(@names, provider, to_string(provider))
end
