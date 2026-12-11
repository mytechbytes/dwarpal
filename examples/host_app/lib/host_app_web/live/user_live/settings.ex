defmodule HostAppWeb.UserLive.Settings do
  use HostAppWeb, :live_view

  alias Dwarpal.Accounts

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header class="text-center">
        Account settings
        <:subtitle>Manage your profile, email address and password</:subtitle>
      </.header>

      <div :if={!@confirmed?} class="alert alert-warning" id="unconfirmed_notice">
        Your email address is not confirmed yet.
        <.link navigate={~p"/users/confirm"} class="underline">Resend the confirmation email</.link>
      </div>

      <.form
        for={@profile_form}
        id="profile_form"
        phx-change="validate_profile"
        phx-submit="update_profile"
      >
        <.input field={@profile_form[:name]} type="text" label="Name" />
        <.input field={@profile_form[:avatar_url]} type="url" label="Avatar URL" />
        <.input field={@profile_form[:locale]} type="select" label="Language" options={@locales} />
        <.input field={@profile_form[:time_zone]} type="text" label="Time zone" />
        <.button phx-disable-with="Saving..." class="btn btn-primary">Save profile</.button>
      </.form>

      <div class="divider" />

      <.form for={@email_form} id="email_form" phx-change="validate_email" phx-submit="update_email">
        <.input
          field={@email_form[:email]}
          type="email"
          label="Email"
          autocomplete="username"
          spellcheck="false"
          required
        />
        <.input
          :if={@has_password?}
          name="current_password"
          id="current_password_for_email"
          type="password"
          label="Current password"
          value={@email_form_current_password}
          errors={@email_form_password_errors}
          autocomplete="current-password"
          required
        />
        <.button phx-disable-with="Changing..." class="btn btn-primary">Change email</.button>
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
          label="Current password"
          value={@current_password}
          autocomplete="current-password"
          required
        />
        <.input
          field={@password_form[:password]}
          type="password"
          label="New password"
          autocomplete="new-password"
          required
        />
        <.input
          field={@password_form[:password_confirmation]}
          type="password"
          label="Confirm new password"
          autocomplete="new-password"
        />
        <input :if={!@has_password?} type="hidden" name="current_password" value="" />
        <.button phx-disable-with="Saving..." class="btn btn-primary">Save password</.button>
      </.form>

      <div :if={@providers != []} id="sign_in_methods">
        <div class="divider" />
        <h2 class="text-lg font-semibold">Sign-in methods</h2>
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
                Unlink
              </button>
            <% else %>
              <.link
                id={"link_#{provider}"}
                href={~p"/auth/#{provider}?intent=link"}
                class="btn btn-sm btn-primary btn-soft"
              >
                Link
              </.link>
            <% end %>
          </li>
        </ul>
      </div>

      <div class="divider" />

      <p class="text-sm">
        <.link href={~p"/users/log-out"} method="delete" id="log_out_everywhere">
          Log out of this device
        </.link>
        ·
        <.link href={~p"/users/log-out?all=true"} method="delete" id="log_out_all">
          Log out of all devices
        </.link>
      </p>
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
       locales: Dwarpal.Config.get([:profile, :locales]),
       current_password: nil,
       email_form_current_password: nil,
       email_form_password_errors: [],
       trigger_submit: false,
       providers: Dwarpal.OAuth.enabled_providers(),
       identities: Dwarpal.Identities.list_identities(user)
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
       |> put_flash(:info, "#{provider_name(provider)} account unlinked.")
       |> assign(identities: Dwarpal.Identities.list_identities(user))}
    else
      {:error, :last_sign_in_method} ->
        {:noreply,
         put_flash(socket, :error, "That is your only way to sign in, so it cannot be removed.")}

      _ ->
        {:noreply, put_flash(socket, :error, "That account is not linked.")}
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
        {:noreply,
         socket
         |> assign(user: user)
         |> put_flash(:info, "Profile updated.")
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
           "A link to confirm your email change has been sent to the new address."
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

  defp provider_name(:google), do: "Google"
  defp provider_name(:microsoft), do: "Microsoft"

  defp linked?(identities, provider),
    do: Enum.any?(identities, &(&1.provider == Atom.to_string(provider)))

  defp can_unlink?(user, provider), do: Dwarpal.Identities.can_unlink?(user, provider)
end
