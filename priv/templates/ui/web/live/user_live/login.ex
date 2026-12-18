defmodule @@WEB_MODULE@@.UserLive.Login do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Accounts, Passkeys}

  def render(assigns) do
    ~H"""
    <@@WEB_MODULE@@.AuthComponents.auth_page
      flash={@flash}
      headline={gettext("One sign-in for every workspace you belong to.")}
    >
      <:bullet>{gettext("Switch between workspaces without signing in again")}</:bullet>
      <:bullet>{gettext("Passkeys, two-factor and single sign-on built in")}</:bullet>
      <:bullet>{gettext("Roles and an audit trail from day one")}</:bullet>

      <div id="login_forms" phx-hook=".EmailSync" class="space-y-5">
        <.header>
          {gettext("Log in")}
          <:subtitle>
            {gettext("Don't have an account?")}
            <.link navigate={~p"/users/register"} class="font-semibold text-primary hover:underline">
              {gettext("Sign up")}
            </.link>
          </:subtitle>
        </.header>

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
            data-email-source
          />
          <.input
            field={@form[:password]}
            type="password"
            label={gettext("Password")}
            autocomplete="current-password"
            spellcheck="false"
          />
          <div class="mb-4 flex items-center justify-between">
            <.input field={f[:remember_me]} type="checkbox" label={gettext("Keep me logged in")} />
            <.link
              navigate={~p"/users/reset-password"}
              class="text-sm font-medium text-primary hover:underline"
            >
              {gettext("Forgot your password?")}
            </.link>
          </div>
          <.button variant="primary" class="w-full">{gettext("Log in")}</.button>
        </.form>

        <%!-- The other ways to sign in use the email typed above: a small hook
              copies it into the hidden field of each form, so the person types
              it once. --%>
        <div class="space-y-3">
          <.divider>{gettext("or")}</.divider>

          <div class="grid gap-3 sm:grid-cols-[repeat(auto-fit,minmax(10rem,1fr))]">
            <.form for={@form} id="login_form_magic" phx-submit="submit_magic">
              <input
                type="hidden"
                name={@form[:email].name}
                value={@form[:email].value}
                id="login_form_magic_email"
                data-email-mirror
              />
              <.button class="w-full" variant="outline">
                <.icon name="hero-envelope" class="size-4 shrink-0" />
                {gettext("Email me a login link")}
              </.button>
            </.form>

            <div :if={@passkeys_enabled?} id="passkey_login" phx-hook=".PasskeyLogin">
              <.form for={@form} id="login_form_passkey" phx-submit="passkey_login">
                <input
                  type="hidden"
                  name={@form[:email].name}
                  value={@form[:email].value}
                  id="login_form_passkey_email"
                  data-email-mirror
                />
                <.button class="w-full" variant="outline" id="passkey_login_button">
                  <.icon name="hero-key" class="size-4 shrink-0" />
                  {gettext("Sign in with a passkey")}
                </.button>
              </.form>
            </div>
          </div>

          <div :if={@sso_enabled?} id="login_form_sso">
            <%!-- Plain string action (not ~p): the SSO routes exist only with workspaces. --%>
            <form action="/sso/start" method="post">
              <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
              <input
                type="hidden"
                name="email"
                value={@form[:email].value}
                id="login_form_sso_email"
                data-email-mirror
              />
              <.button class="w-full" variant="outline" id="sso_login_button">
                <.icon name="hero-building-office" class="size-4 shrink-0" />
                {gettext("Continue with single sign-on")}
              </.button>
            </form>
          </div>
        </div>

        <@@WEB_MODULE@@.AuthComponents.provider_buttons providers={@providers} />
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".EmailSync">
        export default {
          mounted() {
            const src = this.el.querySelector("[data-email-source]")
            const sync = () => this.el.querySelectorAll("[data-email-mirror]").forEach(m => { m.value = src.value })
            src.addEventListener("input", sync)
            src.addEventListener("change", sync)
            sync()
          },
          updated() {
            const src = this.el.querySelector("[data-email-source]")
            this.el.querySelectorAll("[data-email-mirror]").forEach(m => { m.value = src.value })
          }
        }
      </script>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".PasskeyLogin">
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
            this.handleEvent("passkey-complete", ({ token }) => {
              const form = document.createElement("form");
              form.method = "POST";
              form.action = "/users/passkey";
              const add = (n, v) => {
                const i = document.createElement("input");
                i.type = "hidden";
                i.name = n;
                i.value = v;
                form.appendChild(i);
              };
              const csrf = document.querySelector("meta[name='csrf-token']");
              if (csrf) add("_csrf_token", csrf.content);
              add("token", token);
              document.body.appendChild(form);
              form.submit();
            });
          },
        };
      </script>
    </@@WEB_MODULE@@.AuthComponents.auth_page>
    """
  end

  def mount(_params, _session, socket) do
    email = Phoenix.Flash.get(socket.assigns.flash, :email)

    {:ok,
     assign(socket,
       form: to_form(%{"email" => email}, as: "user"),
       providers: Dwarpal.OAuth.enabled_providers(),
       passkeys_enabled?: Passkeys.enabled?(),
       sso_enabled?:
         Dwarpal.Sso.enabled?() and
           Dwarpal.Tenancy.workspace_screens?(Dwarpal.Tenancy.current()),
       passkey_user_id: nil,
       passkey_challenge: nil,
       # Connect info can only be read while mounting.
       client_ip: Dwarpal.Auth.client_ip(get_connect_info(socket, :peer_data))
     )}
  end

  # Passwordless sign-in with a passkey (ID-13): the user names the account by
  # email, the browser signs the challenge, and a short-lived token hands the
  # verified sign-in to the session controller, which sets the cookie.
  def handle_event("passkey_login", %{"user" => %{"email" => email}}, socket) do
    user = Accounts.get_user_by_email(email)

    case user && Passkeys.authentication_options(user) do
      {:ok, challenge, options} ->
        {:noreply,
         socket
         |> assign(passkey_user_id: user.id, passkey_challenge: challenge)
         |> push_event("passkey-authenticate", options)}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("No passkey was found for that email."))}
    end
  end

  def handle_event("passkey_result", response, socket) do
    user = socket.assigns.passkey_user_id && Accounts.get_user(socket.assigns.passkey_user_id)

    case user && Passkeys.authenticate(user, response, socket.assigns.passkey_challenge) do
      {:ok, _passkey} ->
        token = Phoenix.Token.sign(socket.endpoint, "passkey login", user.id)
        {:noreply, push_event(socket, "passkey-complete", %{token: token})}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("That passkey could not be verified."))}
    end
  end

  def handle_event("passkey_failed", %{"message" => _}, socket) do
    {:noreply, put_flash(socket, :error, gettext("Passkey sign-in was cancelled or failed."))}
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
