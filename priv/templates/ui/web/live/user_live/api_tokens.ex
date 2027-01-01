defmodule @@WEB_MODULE@@.UserLive.ApiTokens do
  @moduledoc """
  Personal API tokens (TK-01): create a named, scoped token, see it once, list
  the tokens you have, and revoke one. The raw value is shown only at creation.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.ApiTokens
  alias @@WEB_MODULE@@.ListParams

  @per_page 10

  @impl true
  on_mount({Dwarpal.Auth.LiveHooks, {:require_recent_auth, events: ~w(create), builtin: true}})

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Personal API tokens")}
          <:subtitle>
            {gettext("Tokens let scripts and tools act as you. Treat them like passwords.")}
          </:subtitle>
          <:actions>
            <button
              :if={@enabled}
              type="button"
              phx-click="open_create"
              id="create_token_button"
              class={button_class("primary")}
            >
              {gettext("Create token")}
            </button>
          </:actions>
        </.header>

        <.profile_tabs active={:tokens} />

        <div :if={!@enabled} id="api_tokens_unavailable" class="text-sm">
          {gettext("API tokens are not available.")}
        </div>

        <div :if={@enabled} class="space-y-5">
          <div
            :if={@new_token}
            id="new_token"
            class="space-y-2 rounded-card border border-success bg-success-soft p-4"
          >
            <p class="text-sm font-semibold">
              {gettext("Copy your token now — you will not see it again.")}
            </p>
            <code id="new_token_value" class="block break-all text-sm">
              {@new_token}
            </code>
          </div>

          <.list_toolbar
            id="token_search"
            q={@state.q}
            label={gettext("Search tokens")}
            placeholder={gettext("Search by name or scope")}
            drawer="token_filters_drawer"
            count={ListParams.count(@state)}
          >
            {ngettext("%{count} token", "%{count} tokens", @info.total)}
          </.list_toolbar>

          <.applied_filters
            state={@state}
            clear_path={tokens_path(%{})}
            chips={[
              {gettext("Search"), "q", if(@state.q == "", do: [], else: [@state.q])},
              {gettext("Status"), "status", Enum.map(@state.filters["status"], &status_label/1)}
            ]}
          />

          <div id="token_list">
            <div :if={@total == 0} id="no_tokens">
              <.empty_state title={gettext("You have no tokens yet.")} icon="hero-key" />
            </div>
            <.empty_state :if={@total > 0 and @info.rows == []} title={gettext("No tokens match")}>
              {gettext("Try a different search, or clear the filters.")}
            </.empty_state>

            <.table :if={@info.rows != []} id="tokens"
          sort={@state.sort}
          sort_path={&tokens_path(ListParams.query(%{@state | sort: &1}))} rows={@info.rows} row_id={&"token-#{&1.id}"}>
              <:col :let={token} label={gettext("Name")} sort="name">
                <span class="font-semibold">{token.name || gettext("(unnamed)")}</span>
                <div :if={token.scopes != []} class="mt-1 flex flex-wrap gap-1">
                  <.badge :for={scope <- token.scopes}>{scope}</.badge>
                </div>
                <p class="mt-0.5 text-xs text-ink-muted">
                  {gettext("Added %{date}", date: date(token.inserted_at))}
                </p>
              </:col>
              <:col :let={token} label={gettext("Expires")} sort="expires">
                <span :if={is_nil(token.expires_at)} class="text-ink-faint">{gettext("Never")}</span>
                <span :if={token.expires_at}>{date(token.expires_at)}</span>
                <.badge :if={expired?(token)} variant="warning" class="ml-1">
                  {gettext("Expired")}
                </.badge>
              </:col>
              <:col :let={token} label={gettext("Last used")} sort="used">
                <span :if={is_nil(token.last_used_at)} class="text-ink-faint">
                  {gettext("Never")}
                </span>
                <span :if={token.last_used_at}>{date(token.last_used_at)}</span>
              </:col>
              <:action :let={token}>
                <.row_actions
                  id={"token_actions_#{token.id}"}
                  label={gettext("Actions for %{name}", name: token.name || gettext("(unnamed)"))}
                >
                  <:action
                    phx-click="revoke"
                    phx-value-id={token.id}
                    danger
                    data-confirm={gettext("Revoke this token? Anything using it stops working.")}
                  >
                    {gettext("Revoke")}
                  </:action>
                </.row_actions>
              </:action>
            </.table>
          </div>

          <.list_footer info={@info} path={&tokens_path(ListParams.query(@state, &1))} />
        </div>
      </div>

      <.drawer :if={@drawer == :create} id="create_token_drawer" show on_cancel={JS.push("cancel")}>
        <:title>{gettext("Create token")}</:title>
        <.form for={@form} id="api_token_form" phx-submit="create" class="space-y-2">
          <.input
            field={@form[:name]}
            type="text"
            label={gettext("Name")}
            required
            phx-mounted={JS.focus()}
          />
          <.input
            field={@form[:scopes]}
            type="text"
            label={gettext("Scopes (space-separated, optional)")}
          />
          <.input
            field={@form[:expires_in_days]}
            type="number"
            label={gettext("Expires in days (optional)")}
          />
          <div class="flex gap-2 pt-2">
            <.button variant="primary">{gettext("Create token")}</.button>
            <button type="button" phx-click="cancel" class={button_class("outline")}>
              {gettext("Cancel")}
            </button>
          </div>
        </.form>
      </.drawer>

      <.drawer id="token_filters_drawer">
        <:title>{gettext("Filters")}</:title>
        <form id="token_filters" phx-submit="apply_filters">
          <.choice_group
            name="status[]"
            label={gettext("Status")}
            multiple
            hint={gettext("Select one or more")}
            options={[{gettext("Active"), "active"}, {gettext("Expired"), "expired"}]}
            selected={@state.filters["status"]}
          />
          <.filter_actions drawer="token_filters_drawer" reset_path={tokens_path(%{})} />
        </form>
      </.drawer>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(enabled: ApiTokens.enabled?(), new_token: nil, drawer: nil)
     |> assign_form()}
  end

  # The search, filters and page live in the address.
  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket
     |> assign(state: ListParams.parse(params, %{"status" => ~w(active expired)}))
     |> assign_tokens()}
  end

  @impl true
  def handle_event("search", params, socket), do: {:noreply, move(socket, :search, params)}
  def handle_event("apply_filters", params, socket), do: {:noreply, move(socket, :apply, params)}
  def handle_event("remove_filter", params, socket), do: {:noreply, move(socket, :remove, params)}
  def handle_event("clear_filter", params, socket), do: {:noreply, move(socket, :clear, params)}

  def handle_event("open_create", _params, socket),
    do: {:noreply, socket |> assign(drawer: :create) |> assign_form()}

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, drawer: nil)}

  def handle_event("create", params, socket) do
    user = socket.assigns.current_scope.user

    attrs = %{
      name: params["name"],
      scopes: params["scopes"] |> to_string() |> String.split(),
      expires_in_days: params["expires_in_days"]
    }

    case ApiTokens.create_personal_token(user, attrs) do
      {:ok, {_token, raw}} ->
        {:noreply,
         socket
         |> assign(new_token: raw, drawer: nil)
         |> assign_tokens()
         |> assign_form()}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, gettext("Could not create the token."))}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    ApiTokens.revoke_personal_token(socket.assigns.current_scope.user, id)
    {:noreply, socket |> assign(new_token: nil) |> assign_tokens()}
  end

  defp move(socket, kind, params) do
    push_patch(socket,
      to: tokens_path(ListParams.next_query(socket.assigns.state, kind, params))
    )
  end

  defp sort_keys do
    %{
      "name" => & &1.name,
      "expires" => & &1.expires_at,
      "used" => & &1.last_used_at
    }
  end

  defp assign_tokens(socket) do
    %{state: state} = socket.assigns

    all =
      if socket.assigns.enabled,
        do: ApiTokens.list_personal_tokens(socket.assigns.current_scope.user),
        else: []

    rows =
      Enum.filter(all, fn token ->
        haystack = String.downcase("#{token.name} #{Enum.join(token.scopes, " ")}")

        (state.q == "" or String.contains?(haystack, String.downcase(state.q))) and
          (state.filters["status"] == [] or
             if(expired?(token), do: "expired", else: "active") in state.filters["status"])
      end)

    assign(socket,
      total: length(all),
      info:
        ListParams.paginate(
          ListParams.sort_rows(rows, state.sort, sort_keys()),
          state.page,
          @per_page
        )
    )
  end

  defp assign_form(socket) do
    assign(socket, form: to_form(%{"name" => "", "scopes" => "", "expires_in_days" => ""}))
  end

  defp expired?(%{expires_at: nil}), do: false
  defp expired?(%{expires_at: at}), do: DateTime.compare(at, DateTime.utc_now()) == :lt

  defp status_label("active"), do: gettext("Active")
  defp status_label("expired"), do: gettext("Expired")

  defp date(datetime), do: Calendar.strftime(datetime, "%d %b %Y")

  defp tokens_path(query), do: ListParams.path(~p"/users/settings/api-tokens", query)
end
