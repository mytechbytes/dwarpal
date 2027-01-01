defmodule @@WEB_MODULE@@.UserLive.Passkeys do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Passkeys
  alias @@WEB_MODULE@@.ListParams

  @per_page 10

  on_mount(
    {Dwarpal.Auth.LiveHooks,
     {:require_recent_auth, events: ~w(add registered delete), builtin: true}}
  )

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Passkeys")}
          <:subtitle>
            {gettext("Sign in without a password using your device, fingerprint or a security key.")}
          </:subtitle>
          <:actions>
            <button
              :if={@step == :ready}
              type="button"
              phx-click="open_add"
              id="add_passkey_button"
              class={button_class("primary")}
            >
              {gettext("Add a passkey")}
            </button>
          </:actions>
        </.header>

        <.profile_tabs active={:security} />

        <.alert :if={@step == :unavailable} kind="info" id="passkeys_unavailable">
          {gettext("Passkeys are not available right now.")}
        </.alert>

        <div :if={@step == :ready} id="passkeys_ready" class="space-y-5">
          <.list_toolbar
            id="passkey_search"
            q={@state.q}
            label={gettext("Search passkeys")}
            placeholder={gettext("Search by name")}
            drawer="passkey_filters_drawer"
            count={ListParams.count(@state)}
          >
            {ngettext("%{count} passkey", "%{count} passkeys", @info.total)}
          </.list_toolbar>

          <.applied_filters
            state={@state}
            clear_path={passkeys_path(%{})}
            chips={[
              {gettext("Search"), "q", if(@state.q == "", do: [], else: [@state.q])},
              {gettext("Use"), "use", Enum.map(@state.filters["use"], &use_label/1)}
            ]}
          />

          <div :if={@total == 0} id="no_passkeys">
            <.empty_state title={gettext("You have no passkeys yet.")} icon="hero-finger-print" />
          </div>
          <.empty_state :if={@total > 0 and @info.rows == []} title={gettext("No passkeys match")}>
            {gettext("Try a different search, or clear the filters.")}
          </.empty_state>

          <div :if={@info.rows != []} id="passkey_list">
            <.table id="passkeys"
          sort={@state.sort}
          sort_path={&passkeys_path(ListParams.query(%{@state | sort: &1}))} rows={@info.rows} row_id={&"passkey_#{&1.id}"}>
              <:col :let={passkey} label={gettext("Name")} sort="name">
                <span class="font-semibold">{passkey.label}</span>
                <p class="mt-0.5 text-xs text-ink-muted">
                  {gettext("Added %{date}", date: date(passkey.inserted_at))}
                  <span :if={passkey.last_used_at}>
                    &middot; {gettext("last used %{date}", date: date(passkey.last_used_at))}
                  </span>
                  <span :if={is_nil(passkey.last_used_at)}>
                    &middot; {gettext("Never used")}
                  </span>
                </p>
              </:col>
              <:action :let={passkey}>
                <div class="flex justify-end">
                  <.button
                    phx-click="delete"
                    phx-value-id={passkey.id}
                    variant="danger-soft"
                    size="sm"
                    id={"delete_passkey_#{passkey.id}"}
                    data-confirm={gettext("Remove this passkey?")}
                  >
                    {gettext("Remove")}
                  </.button>
                </div>
              </:action>
            </.table>
          </div>

          <.list_footer info={@info} path={&passkeys_path(ListParams.query(@state, &1))} />
        </div>
      </div>

      <%!-- The hook listens for the browser's passkey prompt; it has no markup. --%>
      <div :if={@step == :ready} id="passkeys_register" phx-hook=".PasskeyRegister" class="hidden">
      </div>

      <.drawer :if={@drawer == :add} id="add_passkey_drawer" show on_cancel={JS.push("cancel")}>
        <:title>{gettext("Add a passkey")}</:title>
        <.form :let={f} for={@form} id="add_passkey_form" phx-submit="add" class="space-y-2">
          <.input
            field={f[:label]}
            type="text"
            label={gettext("Name this passkey (e.g. \"My laptop\")")}
            required
            phx-mounted={JS.focus()}
          />
          <div class="flex gap-2 pt-2">
            <.button variant="primary" id="add_passkey">{gettext("Add a passkey")}</.button>
            <button type="button" phx-click="cancel" class={button_class("outline")}>
              {gettext("Cancel")}
            </button>
          </div>
        </.form>
      </.drawer>

      <.drawer id="passkey_filters_drawer">
        <:title>{gettext("Filters")}</:title>
        <form id="passkey_filters" phx-submit="apply_filters">
          <.choice_group
            name="use[]"
            label={gettext("Use")}
            multiple
            hint={gettext("Select one or more")}
            options={[{gettext("Used"), "used"}, {gettext("Never used"), "never"}]}
            selected={@state.filters["use"]}
          />
          <.filter_actions drawer="passkey_filters_drawer" reset_path={passkeys_path(%{})} />
        </form>
      </.drawer>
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
    {:ok, assign(socket, form: to_form(%{}, as: "passkey"), drawer: nil)}
  end

  # The search, filters and page live in the address.
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket |> assign(state: ListParams.parse(params, %{"use" => ~w(used never)})) |> load()}
  end

  def handle_event("search", params, socket), do: {:noreply, move(socket, :search, params)}
  def handle_event("apply_filters", params, socket), do: {:noreply, move(socket, :apply, params)}
  def handle_event("remove_filter", params, socket), do: {:noreply, move(socket, :remove, params)}
  def handle_event("clear_filter", params, socket), do: {:noreply, move(socket, :clear, params)}

  def handle_event("open_add", _params, socket),
    do: {:noreply, assign(socket, drawer: :add, form: to_form(%{}, as: "passkey"))}

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, drawer: nil)}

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
        {:noreply,
         socket |> assign(drawer: nil) |> put_flash(:info, gettext("Passkey added.")) |> load()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("That passkey could not be added."))}
    end
  end

  def handle_event("passkey_failed", %{"message" => _}, socket) do
    {:noreply, put_flash(socket, :error, gettext("Your device could not create a passkey."))}
  end

  def handle_event("delete", %{"id" => id}, socket) do
    case Passkeys.delete(user(socket), id) do
      :ok ->
        {:noreply, socket |> put_flash(:info, gettext("Passkey removed.")) |> load()}

      {:error, :required} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Two-factor authentication is required for you, so keep a passkey.")
         )}
    end
  end

  defp move(socket, kind, params) do
    push_patch(socket,
      to: passkeys_path(ListParams.next_query(socket.assigns.state, kind, params))
    )
  end

  defp sort_keys do
    %{
      "name" => & &1.label
    }
  end

  defp load(socket) do
    if Passkeys.enabled?() do
      %{state: state} = socket.assigns
      all = Passkeys.list(user(socket))

      rows =
        Enum.filter(all, fn passkey ->
          (state.q == "" or
             String.contains?(String.downcase(passkey.label), String.downcase(state.q))) and
            (state.filters["use"] == [] or
               if(passkey.last_used_at, do: "used", else: "never") in state.filters["use"])
        end)

      assign(socket,
        step: :ready,
        total: length(all),
        info:
          ListParams.paginate(
            ListParams.sort_rows(rows, state.sort, sort_keys()),
            state.page,
            @per_page
          )
      )
    else
      assign(socket, step: :unavailable, total: 0, info: ListParams.paginate([], 1, @per_page))
    end
  end

  defp use_label("used"), do: gettext("Used")
  defp use_label("never"), do: gettext("Never used")

  defp date(datetime), do: Calendar.strftime(datetime, "%d %b %Y")

  defp passkeys_path(query), do: ListParams.path(~p"/users/settings/passkeys", query)

  defp user(socket), do: socket.assigns.current_scope.user
end
