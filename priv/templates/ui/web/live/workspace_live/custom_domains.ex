defmodule @@WEB_MODULE@@.WorkspaceLive.CustomDomains do
  use @@WEB_MODULE@@, :live_view

  # Needs members:manage; a user demoted while the page is open is sent away.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "members:manage"}})

  alias Dwarpal.Workspaces
  alias Dwarpal.Workspaces.{CustomDomain, CustomDomains}
  alias @@WEB_MODULE@@.ListParams

  @per_page 10
  @statuses ~w(verified pending)

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.settings_shell scope={@current_scope} active={:custom_domains}>
        <div class="space-y-5">
          <.header>
            {gettext("Custom domains")}
            <:subtitle>
              {gettext("Serve this workspace on your own hostname once you've verified it.")}
            </:subtitle>
            <:actions>
              <.link
                navigate={Workspaces.path(@current_scope.workspace, "/settings")}
                class={button_class(nil)}
              >
                {gettext("Settings")}
              </.link>
              <@@WEB_MODULE@@.DataTools.export_menu
                scope={@current_scope}
                list="custom_domains"
                path={Workspaces.path(@current_scope.workspace, "/export/custom_domains")}
                query={ListParams.query(@state)}
              />
              <button
                type="button"
                phx-click="open_claim"
                class={button_class("primary")}
                id="claim_host_button"
              >
                {gettext("Claim host")}
              </button>
            </:actions>
          </.header>

          <p :if={not @enabled} id="custom_domains_disabled" class="text-sm text-warning">
            {gettext("Custom domains are switched off for this site.")}
          </p>

          <.list_toolbar
            id="host_search"
            q={@state.q}
            label={gettext("Search hosts")}
            placeholder={gettext("Search by hostname")}
            drawer="host_filters_drawer"
            count={ListParams.count(@state)}
          >
            {ngettext("%{count} host", "%{count} hosts", @info.total)}
          </.list_toolbar>

          <.applied_filters
            state={@state}
            clear_path={hosts_path(@current_scope, %{})}
            chips={[
              {gettext("Search"), "q", if(@state.q == "", do: [], else: [@state.q])},
              {gettext("Status"), "status", Enum.map(@state.filters["status"], &status_label/1)}
            ]}
          />

          <div :if={@total == 0} id="no_custom_domains">
            <.empty_state title={gettext("No custom domains claimed yet.")} icon="hero-globe-alt">
              {gettext("Claim a hostname, then verify it with a DNS record.")}
            </.empty_state>
          </div>
          <.empty_state :if={@total > 0 and @info.rows == []} title={gettext("No hosts match")}>
            {gettext("Try a different search, or clear the filters.")}
          </.empty_state>

          <.table
            :if={@info.rows != []}
            id="custom_domains"
          sort={@state.sort}
          sort_path={&hosts_path(@current_scope, ListParams.query(%{@state | sort: &1}))}
            rows={@info.rows}
            row_id={&"custom_domain_#{&1.id}"}
          >
            <:col :let={domain} label={gettext("Hostname")} sort="host">
              <p class="font-semibold">{domain.host}</p>
              <div :if={not CustomDomain.verified?(domain)} class="mt-1 text-xs text-ink-muted">
                {gettext("Add this DNS TXT record on the host, then verify:")}
                <code class="block break-all">
                  dwarpal-verify={domain.verification_token}
                </code>
              </div>
            </:col>
            <:col :let={domain} label={gettext("Status")} sort="status">
              <.badge :if={CustomDomain.verified?(domain)} variant="success">
                {gettext("Verified")}
              </.badge>
              <.badge :if={not CustomDomain.verified?(domain)} variant="neutral">
                {gettext("Pending")}
              </.badge>
            </:col>
            <:action :let={domain}>
              <.row_actions
                id={"host_actions_#{domain.id}"}
                label={gettext("Actions for %{host}", host: domain.host)}
              >
                <:action
                  :if={not CustomDomain.verified?(domain)}
                  phx-click="verify"
                  phx-value-id={domain.id}
                  variant="primary"
                >
                  {gettext("Verify")}
                </:action>
                <:action
                  phx-click="remove"
                  phx-value-id={domain.id}
                  danger
                  data-confirm={gettext("Remove %{host}?", host: domain.host)}
                >
                  {gettext("Remove")}
                </:action>
              </.row_actions>
            </:action>
          </.table>

          <.list_footer
            info={@info}
            path={&hosts_path(@current_scope, ListParams.query(@state, &1))}
          />
        </div>

        <.drawer :if={@drawer == :claim} id="claim_drawer" show on_cancel={JS.push("cancel")}>
          <:title>{gettext("Claim host")}</:title>
          <form id="claim_form" phx-submit="claim" class="space-y-4">
            <.input
              name="host"
              value=""
              type="text"
              label={gettext("Hostname")}
              placeholder="app.example.com"
              phx-mounted={JS.focus()}
            />
            <p :if={@claim_error} role="alert" class="text-sm text-danger">{@claim_error}</p>
            <div class="flex gap-2">
              <.button phx-disable-with={gettext("Claiming...")} variant="primary">
                {gettext("Claim host")}
              </.button>
              <button type="button" phx-click="cancel" class={button_class("outline")}>
                {gettext("Cancel")}
              </button>
            </div>
          </form>
        </.drawer>

        <.drawer id="host_filters_drawer">
          <:title>{gettext("Filters")}</:title>
          <form id="host_filters" phx-submit="apply_filters">
            <.choice_group
              name="status[]"
              label={gettext("Status")}
              multiple
              hint={gettext("Select one or more")}
              options={[{gettext("Verified"), "verified"}, {gettext("Pending"), "pending"}]}
              selected={@state.filters["status"]}
            />
            <.filter_actions
              drawer="host_filters_drawer"
              reset_path={hosts_path(@current_scope, %{})}
            />
          </form>
        </.drawer>
      </.settings_shell>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket),
    do: {:ok, assign(socket, enabled: CustomDomains.enabled?(), drawer: nil, claim_error: nil)}

  # The search, filters and page live in the address.
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket |> assign(state: ListParams.parse(params, %{"status" => @statuses})) |> load()}
  end

  def handle_event("search", params, socket), do: {:noreply, move(socket, :search, params)}
  def handle_event("apply_filters", params, socket), do: {:noreply, move(socket, :apply, params)}
  def handle_event("remove_filter", params, socket), do: {:noreply, move(socket, :remove, params)}
  def handle_event("clear_filter", params, socket), do: {:noreply, move(socket, :clear, params)}

  def handle_event("open_claim", _params, socket),
    do: {:noreply, assign(socket, drawer: :claim, claim_error: nil)}

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, drawer: nil)}

  def handle_event("claim", %{"host" => host}, socket) do
    case CustomDomains.claim(socket.assigns.current_scope, host) do
      {:ok, _} ->
        {:noreply,
         socket |> assign(drawer: nil) |> put_flash(:info, gettext("Host claimed.")) |> load()}

      {:error, reason} ->
        {:noreply, assign(socket, claim_error: message(reason))}
    end
  end

  def handle_event("verify", %{"id" => id}, socket) do
    case CustomDomains.verify(socket.assigns.current_scope, id) do
      {:ok, _} -> {:noreply, socket |> put_flash(:info, gettext("Host verified.")) |> load()}
      {:error, reason} -> {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("remove", %{"id" => id}, socket) do
    case CustomDomains.remove(socket.assigns.current_scope, id) do
      :ok -> {:noreply, socket |> put_flash(:info, gettext("Host removed.")) |> load()}
      {:error, reason} -> {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  defp move(socket, kind, params) do
    push_patch(socket,
      to:
        hosts_path(
          socket.assigns.current_scope,
          ListParams.next_query(socket.assigns.state, kind, params)
        )
    )
  end

  defp sort_keys do
    %{
      "host" => & &1.host,
      "status" => &CustomDomain.verified?/1
    }
  end

  defp load(socket) do
    %{state: state} = socket.assigns

    all =
      case CustomDomains.list(socket.assigns.current_scope) do
        {:ok, domains} -> domains
        {:error, _} -> []
      end

    assign(socket,
      total: length(all),
      info: ListParams.paginate(matching(all, state), state.page, @per_page)
    )
  end

  @doc false
  # The hosts that match the search and filters, in order.
  def matching(domains, state) do
    domains
    |> Enum.filter(fn domain ->
      (state.q == "" or String.contains?(domain.host, String.downcase(state.q))) and
        (state.filters["status"] == [] or
           if(CustomDomain.verified?(domain), do: "verified", else: "pending") in state.filters[
             "status"
           ])
    end)
    |> ListParams.sort_rows(state.sort, sort_keys())
  end

  defp status_label("verified"), do: gettext("Verified")
  defp status_label("pending"), do: gettext("Pending")

  defp hosts_path(scope, query),
    do: ListParams.path(Workspaces.path(scope.workspace, "/custom-domains"), query)

  defp message(:disabled), do: gettext("Custom domains are switched off for this site.")
  defp message(:invalid_host), do: gettext("Enter a valid hostname, like app.example.com.")
  defp message(:taken), do: gettext("Another workspace has already verified that host.")
  defp message(:dns_unverified), do: gettext("The DNS TXT record was not found yet. Try again.")
  defp message(:forbidden), do: gettext("You cannot manage custom domains.")
  defp message(_), do: gettext("That did not work.")
end
