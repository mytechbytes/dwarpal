defmodule @@WEB_MODULE@@.UserLive.Settings do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Accounts

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="text-center">
        <.header>
          {gettext("Account settings")}
          <:subtitle>{gettext("Manage your profile, email address and password")}</:subtitle>
        </.header>
      </div>

      <div :if={!@confirmed?} class="alert alert-warning" id="unconfirmed_notice">
        {gettext("Your email address is not confirmed yet.")}
        <.link navigate={~p"/users/confirm"} class="underline">
          {gettext("Resend the confirmation email")}
        </.link>
      </div>

      <.form
        for={@profile_form}
        id="profile_form"
        phx-change="validate_profile"
        phx-submit="update_profile"
      >
        <.input field={@profile_form[:name]} type="text" label={gettext("Name")} />
        <.input field={@profile_form[:avatar_url]} type="url" label={gettext("Avatar URL")} />
        <.input
          field={@profile_form[:locale]}
          type="select"
          label={gettext("Language")}
          options={@locales}
        />
        <.input field={@profile_form[:time_zone]} type="text" label={gettext("Time zone")} />
        <.button phx-disable-with={gettext("Saving...")} class="btn btn-primary">
          {gettext("Save profile")}
        </.button>
      </.form>

      <div class="divider" />

      <.form for={@email_form} id="email_form" phx-change="validate_email" phx-submit="update_email">
        <.input
          field={@email_form[:email]}
          type="email"
          label={gettext("Email")}
          autocomplete="username"
          spellcheck="false"
          required
        />
        <.input
          :if={@has_password?}
          name="current_password"
          id="current_password_for_email"
          type="password"
          label={gettext("Current password")}
          value={@email_form_current_password}
          errors={@email_form_password_errors}
          autocomplete="current-password"
          required
        />
        <.button phx-disable-with={gettext("Changing...")} class="btn btn-primary">
          {gettext("Change email")}
        </.button>
      </.form>

      <div class="divider" />

      <.form
        for={@password_form}
        id="password_form"
        action={~p"/users/settings/password"}
        method="post"
        phx-change="validate_password"
        phx-submit="update_password"
        phx-trigger-action={@trigger_submit}
      >
        <.input
          :if={@has_password?}
          name="current_password"
          id="current_password_for_password"
          type="password"
          label={gettext("Current password")}
          value={@current_password}
          autocomplete="current-password"
          required
        />
        <.input
          field={@password_form[:password]}
          type="password"
          label={gettext("New password")}
          autocomplete="new-password"
          required
        />
        <.input
          field={@password_form[:password_confirmation]}
          type="password"
          label={gettext("Confirm new password")}
          autocomplete="new-password"
        />
        <input :if={!@has_password?} type="hidden" name="current_password" value="" />
        <.button phx-disable-with={gettext("Saving...")} class="btn btn-primary">
          {gettext("Save password")}
        </.button>
      </.form>

      <div :if={@providers != []} id="sign_in_methods">
        <div class="divider" />
        <h2 class="text-lg font-semibold">{gettext("Sign-in methods")}</h2>
        <ul class="mt-2 space-y-2">
          <li
            :for={provider <- @providers}
            id={"provider_#{provider}"}
            class="flex items-center justify-between"
          >
            <span>{provider_name(provider)}</span>
            <%= if linked?(@identities, provider) do %>
              <button
                id={"unlink_#{provider}"}
                phx-click="unlink"
                phx-value-provider={provider}
                disabled={!can_unlink?(@user, provider)}
                class="btn btn-sm btn-soft"
              >
                {gettext("Unlink")}
              </button>
            <% else %>
              <.link
                id={"link_#{provider}"}
                href={~p"/auth/#{provider}?intent=link"}
                class="btn btn-sm btn-primary btn-soft"
              >
                {gettext("Link")}
              </.link>
            <% end %>
          </li>
        </ul>
      </div>

      <div class="divider" />

      <p class="text-sm">
        <.link navigate={~p"/users/sessions"} id="your_sessions">
          {gettext("Your devices and sessions")}
        </.link>
        <span :if={Dwarpal.Settings.enabled?("two_factor.enabled")}>
          ·
          <.link navigate={~p"/users/settings/two-factor"} id="two_factor_link">
            {gettext("Two-factor authentication")}
          </.link>
        </span>
        <span :if={Dwarpal.Passkeys.enabled?()}>
          ·
          <.link navigate={~p"/users/settings/passkeys"} id="passkeys_link">
            {gettext("Passkeys")}
          </.link>
        </span>
        <span :if={Dwarpal.ApiTokens.enabled?()}>
          ·
          <.link navigate={~p"/users/settings/api-tokens"} id="api_tokens_link">
            {gettext("API tokens")}
          </.link>
        </span>
        ·
        <.link href={~p"/users/log-out"} method="delete" id="log_out_everywhere">
          {gettext("Log out of this device")}
        </.link>
        ·
        <.link href={~p"/users/log-out?all=true"} method="delete" id="log_out_all">
          {gettext("Log out of all devices")}
        </.link>
      </p>

      <div
        :if={
          Dwarpal.Settings.enabled?("account.export_enabled") or
            Dwarpal.Settings.enabled?("account.deletion_enabled")
        }
        class="divider"
      />

      <section
        :if={
          Dwarpal.Settings.enabled?("account.export_enabled") or
            Dwarpal.Settings.enabled?("account.deletion_enabled")
        }
        id="account_data"
        class="space-y-3"
      >
        <h2 class="text-sm font-semibold">{gettext("Your data")}</h2>

        <p :if={Dwarpal.Settings.enabled?("account.export_enabled")} class="text-sm">
          <.link href={~p"/users/settings/export"} id="export_data">
            {gettext("Download a copy of your data")}
          </.link>
        </p>

        <div :if={Dwarpal.Settings.enabled?("account.deletion_enabled")}>
          <%= if @deletion_scheduled_at do %>
            <p class="text-sm text-error" id="deletion_scheduled">
              {gettext("Your account is scheduled for deletion on %{date}.",
                date: Calendar.strftime(@deletion_scheduled_at, "%Y-%m-%d")
              )}
            </p>
            <.link
              href={~p"/users/settings/delete/cancel"}
              method="post"
              id="cancel_deletion"
              class="btn btn-sm"
            >
              {gettext("Cancel deletion")}
            </.link>
          <% else %>
            <.link
              href={~p"/users/settings/delete"}
              method="post"
              id="delete_account"
              class="btn btn-sm btn-error btn-outline"
              data-confirm={
                gettext("Delete your account? Sign back in during the grace window to cancel.")
              }
            >
              {gettext("Delete account")}
            </.link>
          <% end %>
        </div>
      </section>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user

    {:ok,
     socket
     |> assign(
       user: user,
       confirmed?: Accounts.confirmed?(user),
       has_password?: user.hashed_password != nil,
       locales: locale_options(),
       current_password: nil,
       email_form_current_password: nil,
       email_form_password_errors: [],
       trigger_submit: false,
       providers: Dwarpal.OAuth.enabled_providers(),
       identities: Dwarpal.Identities.list_identities(user),
       deletion_scheduled_at: user.deletion_scheduled_at
     )
     |> assign_profile_form(Accounts.change_user_profile(user))
     |> assign_email_form(Accounts.change_user_email(user))
     |> assign_password_form(Accounts.change_user_password(user))}
  end

  ## Sign-in methods

  def handle_event("unlink", %{"provider" => provider}, socket) do
    user = socket.assigns.user

    with {:ok, provider} <- Dwarpal.OAuth.parse_provider(provider),
         :ok <- Dwarpal.Identities.unlink_identity(user, provider) do
      {:noreply,
       socket
       |> put_flash(
         :info,
         gettext("%{provider} account unlinked.", provider: provider_name(provider))
       )
       |> assign(identities: Dwarpal.Identities.list_identities(user))}
    else
      {:error, :last_sign_in_method} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("That is your only way to sign in, so it cannot be removed.")
         )}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("That account is not linked."))}
    end
  end

  ## Profile

  def handle_event("validate_profile", %{"user" => params}, socket) do
    changeset = Accounts.change_user_profile(socket.assigns.user, params)
    {:noreply, assign_profile_form(socket, Map.put(changeset, :action, :validate))}
  end

  def handle_event("update_profile", %{"user" => params}, socket) do
    case Accounts.update_user_profile(socket.assigns.user, params) do
      {:ok, user} ->
        # Switch the page to the chosen language before the message is built.
        Dwarpal.Locale.set(user.locale)

        {:noreply,
         socket
         |> assign(user: user, locale: user.locale)
         |> put_flash(:info, gettext("Profile updated."))
         |> assign_profile_form(Accounts.change_user_profile(user))}

      {:error, changeset} ->
        {:noreply, assign_profile_form(socket, changeset)}
    end
  end

  ## Email

  def handle_event("validate_email", params, socket) do
    %{"user" => user_params} = params
    changeset = Accounts.change_user_email(socket.assigns.user, user_params)

    {:noreply,
     socket
     |> assign(email_form_current_password: params["current_password"])
     |> assign_email_form(Map.put(changeset, :action, :validate))}
  end

  def handle_event("update_email", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.user

    case Accounts.request_user_email_change(
           user,
           params["current_password"],
           user_params,
           &url(~p"/users/settings/confirm-email/#{&1}")
         ) do
      {:ok, _new_email} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext("A link to confirm your email change has been sent to the new address.")
         )
         |> assign(email_form_current_password: nil, email_form_password_errors: [])
         |> assign_email_form(Accounts.change_user_email(user))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(email_form_password_errors: field_errors(changeset, :current_password))
         |> assign_email_form(changeset)}
    end
  end

  ## Password

  def handle_event("validate_password", params, socket) do
    %{"user" => user_params} = params
    changeset = Accounts.change_user_password(socket.assigns.user, user_params)

    {:noreply,
     socket
     |> assign(current_password: params["current_password"])
     |> assign_password_form(Map.put(changeset, :action, :validate))}
  end

  def handle_event("update_password", params, socket) do
    %{"user" => user_params} = params
    changeset = Accounts.change_user_password(socket.assigns.user, user_params)

    if changeset.valid? do
      # The form posts to a controller, because changing the password signs
      # the user in again with a fresh session.
      {:noreply, assign(socket, trigger_submit: true)}
    else
      {:noreply, assign_password_form(socket, Map.put(changeset, :action, :insert))}
    end
  end

  defp assign_profile_form(socket, changeset),
    do: assign(socket, profile_form: to_form(changeset, as: "user", id: "profile_form"))

  defp assign_email_form(socket, changeset),
    do: assign(socket, email_form: to_form(changeset, as: "user", id: "email_form"))

  defp assign_password_form(socket, changeset),
    do: assign(socket, password_form: to_form(changeset, as: "user", id: "password_form"))

  defp field_errors(changeset, field) do
    for {^field, {message, _opts}} <- changeset.errors, do: message
  end

  # How each language is named in its own language.
  @locale_names %{"en" => "English", "hi" => "हिन्दी"}

  defp locale_options do
    for locale <- Dwarpal.Config.get([:profile, :locales]) do
      {Map.get(@locale_names, Dwarpal.Locale.language(locale), locale), locale}
    end
  end

  defp provider_name(:google), do: "Google"
  defp provider_name(:microsoft), do: "Microsoft"

  defp linked?(identities, provider),
    do: Enum.any?(identities, &(&1.provider == Atom.to_string(provider)))

  defp can_unlink?(user, provider), do: Dwarpal.Identities.can_unlink?(user, provider)
end
