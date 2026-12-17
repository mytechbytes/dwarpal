defmodule @@WEB_MODULE@@.UserLive.Passkeys do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Passkeys

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-md space-y-6">
        <.header>
          {gettext("Passkeys")}
          <:subtitle>
            {gettext("Sign in without a password using your device, fingerprint or a security key.")}
          </:subtitle>
          <:actions>
            <.link navigate={~p"/users/settings"} class="btn btn-soft">{gettext("Back")}</.link>
          </:actions>
        </.header>

        <div :if={@step == :unavailable} class="alert alert-info" id="passkeys_unavailable">
          {gettext("Passkeys are not available right now.")}
        </div>

        <div :if={@step == :ready} id="passkeys_ready" class="space-y-6">
          <div id="passkeys_register" phx-hook=".PasskeyRegister" class="space-y-4">
            <.form :let={f} for={@form} id="add_passkey_form" phx-submit="add">
              <.input
                field={f[:label]}
                type="text"
                label={gettext("Name this passkey (e.g. \"My laptop\")")}
                required
              />
              <.button class="btn btn-primary" id="add_passkey">{gettext("Add a passkey")}</.button>
            </.form>
          </div>

          <div :if={@passkeys == []} class="text-sm text-base-content/60" id="no_passkeys">
            {gettext("You have no passkeys yet.")}
          </div>

          <ul :if={@passkeys != []} class="divide-y divide-base-200" id="passkey_list">
            <li
              :for={passkey <- @passkeys}
              id={"passkey_#{passkey.id}"}
              class="flex items-center justify-between py-3"
            >
              <div>
                <p class="font-medium">{passkey.label}</p>
                <p class="text-xs text-base-content/60">
                  {gettext("Added %{date}", date: Calendar.strftime(passkey.inserted_at, "%Y-%m-%d"))}
                  <span :if={passkey.last_used_at}>
                    · {gettext("last used %{date}",
                      date: Calendar.strftime(passkey.last_used_at, "%Y-%m-%d")
                    )}
                  </span>
                </p>
              </div>
              <.button
                phx-click="delete"
                phx-value-id={passkey.id}
                class="btn btn-soft btn-error btn-sm"
                id={"delete_passkey_#{passkey.id}"}
                data-confirm={gettext("Remove this passkey?")}
              >
                {gettext("Remove")}
              </.button>
            </li>
          </ul>
        </div>
      </div>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".PasskeyRegister">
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
            this.handleEvent("passkey-register", async (opts) => {
              try {
                const publicKey = {
                  ...opts,
                  challenge: toBuf(opts.challenge),
                  user: { ...opts.user, id: toBuf(opts.user.id) },
                  excludeCredentials: (opts.excludeCredentials || []).map((c) => ({ ...c, id: toBuf(c.id) })),
                };
                const cred = await navigator.credentials.create({ publicKey });
                this.pushEvent("registered", {
                  attestationObject: toB64(cred.response.attestationObject),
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

  def mount(_params, _session, socket) do
    {:ok, assign(socket, form: to_form(%{}, as: "passkey")) |> load()}
  end

  def handle_event("add", %{"passkey" => %{"label" => label}}, socket) do
    {challenge, options} = Passkeys.registration_options(user(socket))

    {:noreply,
     socket
     |> assign(challenge: challenge, label: label)
     |> push_event("passkey-register", options)}
  end

  def handle_event("registered", response, socket) do
    case Passkeys.register(user(socket), response, socket.assigns.challenge, socket.assigns.label) do
      {:ok, _passkey} ->
        {:noreply, socket |> put_flash(:info, gettext("Passkey added.")) |> load()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("That passkey could not be added."))}
    end
  end

  def handle_event("passkey_failed", %{"message" => _}, socket) do
    {:noreply, put_flash(socket, :error, gettext("Your device could not create a passkey."))}
  end

  def handle_event("delete", %{"id" => id}, socket) do
    Passkeys.delete(user(socket), id)
    {:noreply, socket |> put_flash(:info, gettext("Passkey removed.")) |> load()}
  end

  defp load(socket) do
    if Passkeys.enabled?() do
      assign(socket, step: :ready, passkeys: Passkeys.list(user(socket)))
    else
      assign(socket, step: :unavailable, passkeys: [])
    end
  end

  defp user(socket), do: socket.assigns.current_scope.user
end
