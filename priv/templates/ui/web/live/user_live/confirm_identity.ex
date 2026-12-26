defmodule @@WEB_MODULE@@.UserLive.ConfirmIdentity do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Passkeys, Reauth}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-md space-y-6">
        <.header>
          {gettext("Confirm it is you")}
          <:subtitle>{gettext("This keeps your account safe before a sensitive change.")}</:subtitle>
        </.header>

        <.button
          :if={@live_action == :link}
          phx-click="use_link"
          variant="primary"
          class="w-full"
          id="use_reauth_link"
        >
          {gettext("Confirm")}
        </.button>

        <div :if={@live_action == :new} class="space-y-6">
          <.form
            :let={f}
            :if={:password in @methods}
            for={@form}
            id="reauth_password_form"
            phx-submit="password"
          >
            <.input
              field={f[:password]}
              type="password"
              label={gettext("Password")}
              autocomplete="current-password"
              required
            />
            <.button variant="primary" class="w-full">{gettext("Confirm")}</.button>
          </.form>

          <.form :let={f} :if={:code in @methods} for={@form} id="reauth_code_form" phx-submit="code">
            <.input
              field={f[:code]}
              type="text"
              label={gettext("Code from your app")}
              autocomplete="one-time-code"
              inputmode="numeric"
              required
            />
            <.button class="w-full">{gettext("Confirm with a code")}</.button>
          </.form>

          <div :if={:passkey in @methods} id="passkey_confirm" phx-hook=".PasskeyConfirm">
            <.button phx-click="passkey" variant="outline" class="w-full" id="reauth_passkey">
              {gettext("Confirm with a passkey")}
            </.button>
          </div>

          <div :if={:email in @methods} class="space-y-3">
            <p class="text-sm text-ink-muted">
              {gettext("We will email you a link that works once, for 15 minutes.")}
            </p>
            <.button phx-click="send_link" variant="primary" class="w-full" id="send_reauth_link">
              {gettext("Email me a link")}
            </.button>
          </div>
        </div>
      </div>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".PasskeyConfirm">
        const toBuf = (s) => {
          s = s.replace(/-/g, "+").replace(/_/g, "/");
          const pad = s.length % 4 ? "=".repeat(4 - (s.length % 4)) : "";
          const bin = atob(s + pad);
          const out = new Uint8Array(bin.length);
          for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
          return out.buffer;
        };
        const toB64 = (buf) => {
          const bytes = new Uint8Array(buf);
          let bin = "";
          for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
          return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
        };
        export default {
          mounted() {
            this.handleEvent("passkey-authenticate", async (opts) => {
              try {
                const publicKey = {
                  challenge: toBuf(opts.challenge),
                  rpId: opts.rpId,
                  timeout: opts.timeout,
                  userVerification: opts.userVerification,
                  allowCredentials: (opts.allowCredentials || []).map((c) => ({ ...c, id: toBuf(c.id) })),
                };
                const cred = await navigator.credentials.get({ publicKey });
                this.pushEvent("passkey_result", {
                  credentialId: toB64(cred.rawId),
                  authenticatorData: toB64(cred.response.authenticatorData),
                  signature: toB64(cred.response.signature),
                  clientDataJSON: toB64(cred.response.clientDataJSON),
                });
              } catch (e) {
                this.pushEvent("passkey_failed", { message: (e && e.message) || "error" });
              }
            });
          },
        };
      </script>
    </Layouts.app>
    """
  end

  def mount(params, session, socket) do
    {:ok,
     assign(socket,
       form: to_form(%{}, as: "reauth"),
       methods: Reauth.methods(user(socket)),
       return_to: Reauth.return_to(params, session),
       token: params["token"],
       challenge: nil
     )}
  end

  def handle_event("password", %{"reauth" => %{"password" => password}}, socket),
    do: {:noreply, confirm(socket, {:password, password})}

  def handle_event("code", %{"reauth" => %{"code" => code}}, socket),
    do: {:noreply, confirm(socket, {:code, code})}

  def handle_event("passkey", _params, socket) do
    case Passkeys.authentication_options(user(socket)) do
      {:ok, options, challenge} ->
        {:noreply,
         socket |> assign(challenge: challenge) |> push_event("passkey-authenticate", options)}

      {:error, _} ->
        {:noreply, failed(socket)}
    end
  end

  def handle_event("passkey_result", response, socket) do
    with %{} = challenge <- socket.assigns.challenge,
         {:ok, _passkey} <- Passkeys.authenticate(user(socket), response, challenge) do
      Reauth.touch(user(socket))
      {:noreply, done(socket)}
    else
      _ -> {:noreply, failed(socket)}
    end
  end

  def handle_event("passkey_failed", %{"message" => _}, socket),
    do: {:noreply, failed(socket)}

  def handle_event("send_link", _params, socket) do
    query = [return_to: socket.assigns.return_to]

    Reauth.deliver_link(user(socket), &url(~p"/users/confirm-identity/#{&1}?#{query}"))

    {:noreply, put_flash(socket, :info, gettext("Check your email for the link."))}
  end

  def handle_event("use_link", _params, socket) do
    case Reauth.confirm_link(user(socket), socket.assigns.token) do
      :ok ->
        {:noreply, done(socket)}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, gettext("The link is invalid or it has expired."))}
    end
  end

  defp confirm(socket, proof) do
    case Reauth.confirm(user(socket), proof) do
      :ok ->
        done(socket)

      {:error, :locked} ->
        put_flash(socket, :error, gettext("Too many attempts. Try again later."))

      {:error, :invalid} ->
        failed(socket)
    end
  end

  defp done(socket), do: redirect(socket, to: socket.assigns.return_to)
  defp failed(socket), do: put_flash(socket, :error, gettext("That did not match. Try again."))
  defp user(socket), do: socket.assigns.current_scope.user
end
