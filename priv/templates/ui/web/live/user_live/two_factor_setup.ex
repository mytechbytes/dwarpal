defmodule @@WEB_MODULE@@.UserLive.TwoFactorSetup do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.TwoFactor

  on_mount(
    {Dwarpal.Auth.LiveHooks,
     {:require_recent_auth, events: ~w(enable confirm disable regenerate), builtin: true}}
  )

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-md space-y-6">
        <.header>
          {gettext("Two-factor authentication")}
          <:subtitle>
            {gettext("Protect your account with a code from an authenticator app.")}
          </:subtitle>
        </.header>

        <.profile_tabs active={:security} />

        <.alert :if={@step == :unavailable} kind="info" id="two_factor_unavailable">
          {gettext("Two-factor authentication is not available right now.")}
        </.alert>

        <div :if={@step == :idle} id="two_factor_idle" class="space-y-4">
          <p class="text-sm text-ink-muted">
            {gettext("Two-factor authentication is off for your account.")}
          </p>
          <.button phx-click="enable" variant="primary" id="enable_two_factor">
            {gettext("Set up two-factor authentication")}
          </.button>
        </div>

        <div :if={@step == :enroll} id="two_factor_enroll" class="space-y-4">
          <p class="text-sm text-ink-muted">
            {gettext(
              "Scan this with your authenticator app, or enter the key by hand, then type the code it shows."
            )}
          </p>
          <p class="text-sm">
            {gettext("Setup key")}: <code class="font-mono" id="two_factor_secret">{@secret}</code>
          </p>
          <p class="text-xs break-all text-ink-faint" id="two_factor_uri">{@uri}</p>

          <.form :let={f} for={@form} id="confirm_two_factor_form" phx-submit="confirm">
            <.input
              field={f[:code]}
              type="text"
              label={gettext("Code from your app")}
              autocomplete="one-time-code"
              inputmode="numeric"
              spellcheck="false"
              required
            />
            <.button variant="primary">{gettext("Turn on two-factor")}</.button>
          </.form>
        </div>

        <div :if={@step == :codes} id="two_factor_codes" class="space-y-4">
          <.alert kind="success">
            {gettext(
              "Two-factor authentication is on. Save these recovery codes somewhere safe — each works once if you lose your authenticator."
            )}
          </.alert>
          <ul class="font-mono text-sm grid grid-cols-2 gap-1" id="recovery_codes">
            <li :for={code <- @codes}>{code}</li>
          </ul>
          <.button phx-click="done" variant="primary" id="recovery_codes_done">
            {gettext("I have saved these")}
          </.button>
        </div>

        <div :if={@step == :enabled} id="two_factor_enabled" class="space-y-4">
          <.alert kind="success">
            {gettext("Two-factor authentication is on for your account.")}
          </.alert>
          <p class="text-sm text-ink-muted">
            {gettext("Recovery codes left: %{count}", count: @remaining)}
          </p>
          <div class="flex gap-2">
            <.button phx-click="regenerate" id="regenerate_codes">
              {gettext("Generate new recovery codes")}
            </.button>
            <.button
              phx-click="disable"
              variant="danger-soft"
              id="disable_two_factor"
              data-confirm={gettext("Turn off two-factor authentication?")}
            >
              {gettext("Turn off")}
            </.button>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    {:ok, assign(socket, load(socket))}
  end

  def handle_event("enable", _params, socket) do
    %{secret: secret, uri: uri} = TwoFactor.begin_enrollment(user(socket))

    {:noreply,
     assign(socket, step: :enroll, secret: secret, uri: uri, form: to_form(%{}, as: "totp"))}
  end

  def handle_event("confirm", %{"totp" => %{"code" => code}}, socket) do
    case TwoFactor.confirm_enrollment(user(socket), code) do
      {:ok, codes} ->
        {:noreply, socket |> clear_flash(:error) |> assign(step: :codes, codes: codes)}

      :error ->
        {:noreply, put_flash(socket, :error, gettext("That code is not valid. Try again."))}
    end
  end

  def handle_event("regenerate", _params, socket) do
    case TwoFactor.regenerate_recovery_codes(user(socket)) do
      {:ok, codes} -> {:noreply, assign(socket, step: :codes, codes: codes)}
      :error -> {:noreply, put_flash(socket, :error, gettext("Something went wrong."))}
    end
  end

  def handle_event("disable", _params, socket) do
    case TwoFactor.disable(user(socket)) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Two-factor authentication is off."))
         |> assign(load(socket))}

      {:error, :required} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Two-factor authentication is required for you, so it cannot be turned off.")
         )}
    end
  end

  def handle_event("done", _params, socket), do: {:noreply, assign(socket, load(socket))}

  defp load(socket) do
    user = user(socket)

    cond do
      not Dwarpal.Settings.enabled?("two_factor.enabled") ->
        %{step: :unavailable}

      TwoFactor.enabled_for?(user) ->
        %{step: :enabled, remaining: TwoFactor.recovery_codes_remaining(user)}

      true ->
        %{step: :idle}
    end
  end

  defp user(socket), do: socket.assigns.current_scope.user
end
