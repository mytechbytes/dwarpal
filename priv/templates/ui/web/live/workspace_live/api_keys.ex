defmodule @@WEB_MODULE@@.WorkspaceLive.ApiKeys do
  use @@WEB_MODULE@@, :live_view

  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "api_keys:manage"}})

  on_mount({Dwarpal.Auth.LiveHooks, {:require_recent_auth, events: ~w(create), builtin: true}})

  alias Dwarpal.ApiKeys
  alias @@WEB_MODULE@@.ListParams
  alias Dwarpal.Workspaces

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("API keys")}
          <:subtitle>{gettext("Keys your own servers use to call this workspace.")}</:subtitle>
          <:actions>
            <@@WEB_MODULE@@.DataTools.export_menu
              scope={@current_scope}
              list="api_keys"
              path={Workspaces.path(@current_scope.workspace, "/export/api_keys")}
              query={ListParams.query(@state)}
            />
          </:actions>
        </.header>

        <.alert :if={!@enabled?} kind="info" id="api_keys_off">
          {gettext("API keys are not available right now.")}
        </.alert>

        <div :if={@secret} id="api_key_secret_box">
          <.alert kind="success">{gettext("Copy the secret now. It is not shown again.")}</.alert>
          <p class="mt-2 break-all font-mono text-sm" id="api_key_secret">{@secret}</p>
        </div>

        <section :if={@enabled?} class="rounded-card border border-line bg-surface p-4 shadow-card">
          <h2 class="font-semibold text-ink">{gettext("Create a key")}</h2>
          <.form for={@form} id="api_key_form" phx-submit="create" class="mt-3 space-y-3">
            <.input field={@form[:name]} type="text" label={gettext("Name")} required />
            <.input
              :if={length(@modes) > 1}
              field={@form[:mode]}
              type="select"
              label={gettext("Kind")}
              options={for mode <- @modes, do: {mode_label(mode), Atom.to_string(mode)}}
            />
            <fieldset class="flex flex-wrap gap-3">
              <legend class="mb-1 text-sm font-semibold text-ink">{gettext("Permissions")}</legend>
              <label :for={scope <- @scopes} class="flex items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  name="key[scopes][]"
                  value={scope}
                  class="size-[18px] rounded-[4px] accent-primary"
                />
                {scope}
              </label>
            </fieldset>
            <p :for={{message, _} <- @form[:scopes].errors} class="text-sm font-semibold text-ink">
              {message}
            </p>
            <.input
              field={@form[:expires_in_days]}
              type="number"
              min="1"
              max="3650"
              label={gettext("Expires after (days, optional)")}
            />
            <.button variant="primary" size="sm">{gettext("Create key")}</.button>
          </.form>
        </section>

        <.list_toolbar
          :if={@total > 0}
          id="api_key_search"
          q={@state.q}
          label={gettext("Search keys")}
          placeholder={gettext("Search by name or permission")}
        >
          {ngettext("%{count} key", "%{count} keys", length(@keys))}
        </.list_toolbar>

        <p :if={@keys == []} id="no_api_keys" class="text-sm text-ink-faint">
          {if @total == 0, do: gettext("No keys yet."), else: gettext("No keys match.")}
        </p>

        <.table
          :if={@keys != []}
          id="api_key_list"
          rows={@keys}
          row_id={&"key_#{&1.id}"}
          sort={@state.sort}
          sort_path={&keys_path(@current_scope, ListParams.query(%{@state | sort: &1}))}
        >
          <:col :let={key} label={gettext("Name")} sort="name">
            <p class="font-medium">
              {key.name}
              <.badge :if={!key.enabled} variant="warning">{gettext("Switched off")}</.badge>
            </p>
            <p class="break-all font-mono text-xs text-ink-muted">
              {key.key_id} · …{key.secret_hint}
            </p>
          </:col>
          <:col :let={key} label={gettext("Permissions")} class="max-sm:hidden">
            {Enum.join(key.scopes, ", ")}
          </:col>
          <:col :let={key} label={gettext("Last used")} sort="used">{used(key)}</:col>
          <:col :let={key} label={gettext("Expires")} sort="expires" class="max-sm:hidden">
            <span :if={key.expires_at}>{date(key.expires_at)}</span>
            <span :if={!key.expires_at} class="text-ink-faint">{gettext("Never")}</span>
          </:col>
          <:col :let={key} label={gettext("Actions")}>
            <div class="flex gap-2">
              <.button size="sm" phx-click="toggle" phx-value-id={key.id} id={"toggle_#{key.id}"}>
                {if key.enabled, do: gettext("Switch off"), else: gettext("Switch on")}
              </.button>
              <.button
                size="sm"
                variant="danger-soft"
                phx-click="delete"
                phx-value-id={key.id}
                id={"delete_#{key.id}"}
                data-confirm={gettext("Delete this key? Anything using it stops working.")}
              >
                {gettext("Delete")}
              </.button>
            </div>
          </:col>
        </.table>
      </div>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(
       enabled?: ApiKeys.enabled?(),
       modes: ApiKeys.modes(),
       scopes: ApiKeys.grantable_scopes(scope),
       secret: nil,
       form: blank()
     )}
  end

  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(state: ListParams.parse(params, %{})) |> load()}
  end

  def handle_event("search", params, socket) do
    query = ListParams.next_query(socket.assigns.state, :search, params)
    {:noreply, push_patch(socket, to: keys_path(socket.assigns.current_scope, query))}
  end

  def handle_event("create", %{"key" => params}, socket) do
    params = Map.put_new(params, "scopes", [])

    case ApiKeys.create(socket.assigns.current_scope, params) do
      {:ok, _key, secret} ->
        {:noreply, socket |> assign(secret: secret, form: blank()) |> load()}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, gettext("You are not allowed to do that."))}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, as: "key", action: :insert))}
    end
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    enabled? = Enum.any?(socket.assigns.keys, &(&1.id == id and &1.enabled))
    result = ApiKeys.set_enabled(socket.assigns.current_scope, id, !enabled?)
    {:noreply, after_change(socket, result)}
  end

  def handle_event("delete", %{"id" => id}, socket),
    do: {:noreply, after_change(socket, ApiKeys.delete(socket.assigns.current_scope, id))}

  defp after_change(socket, {:error, _}),
    do: socket |> put_flash(:error, gettext("That could not be saved.")) |> load()

  defp after_change(socket, _ok), do: socket |> put_flash(:info, gettext("Done.")) |> load()

  defp load(socket) do
    %{current_scope: scope, state: state} = socket.assigns
    all = ApiKeys.list(scope)

    assign(socket, keys: matching(all, state), total: length(all))
  end

  @doc false
  # The keys that match the search, in order.
  def matching(keys, state) do
    needle = String.downcase(state.q)

    keys
    |> Enum.filter(fn key ->
      String.contains?(String.downcase("#{key.name} #{Enum.join(key.scopes, " ")}"), needle)
    end)
    |> ListParams.sort_rows(state.sort, sort_keys())
  end

  defp sort_keys do
    %{"name" => & &1.name, "used" => & &1.last_used_at, "expires" => & &1.expires_at}
  end

  defp keys_path(scope, query),
    do: ListParams.path(Workspaces.path(scope.workspace, "/api-keys"), query)

  defp blank, do: to_form(%{"name" => ""}, as: "key")

  defp mode_label(:bearer), do: gettext("Bearer token")
  defp mode_label(:signed), do: gettext("Signed requests")

  defp used(%{last_used_at: nil}), do: gettext("never used")
  defp used(%{last_used_at: at}), do: gettext("last used %{date}", date: date(at))

  defp date(at), do: Calendar.strftime(at, "%d %b %Y")
end
