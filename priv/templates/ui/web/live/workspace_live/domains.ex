defmodule @@WEB_MODULE@@.WorkspaceLive.Domains do
  use @@WEB_MODULE@@, :live_view

  # Needs members:manage; a user demoted while the page is open is sent away.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "members:manage"}})

  alias Dwarpal.{Permissions, Workspaces}
  alias Dwarpal.Workspaces.{Domain, Domains}
  alias @@WEB_MODULE@@.ListParams

  @per_page 10
  @statuses ~w(verified pending)

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.settings_shell scope={@current_scope} active={:domains}>
        <div class="space-y-5">
          <.header>
            {gettext("Domains")}
            <:subtitle>
              {gettext("Let people with a verified email at your domain join automatically.")}
            </:subtitle>
            <:actions>
              <.link
                navigate={Workspaces.path(@current_scope.workspace, "/members")}
                class={button_class(nil)}
              >
                {gettext("Members")}
              </.link>
              <@@WEB_MODULE@@.DataTools.export_menu
                scope={@current_scope}
                list="domains"
                path={Workspaces.path(@current_scope.workspace, "/export/domains")}
                query={ListParams.query(@state)}
              />
              <button
                type="button"
                phx-click="open_claim"
                class={button_class("primary")}
                id="claim_domain_button"
              >
                {gettext("Claim domain")}
              </button>
            </:actions>
          </.header>

          <p :if={not @enabled} id="domains_disabled" class="text-sm text-warning">
            {gettext("Join-by-domain is switched off for this site.")}
          </p>

          <.list_toolbar
            id="domain_search"
            q={@state.q}
            label={gettext("Search domains")}
            placeholder={gettext("Search by domain")}
            drawer="domain_filters_drawer"
            count={ListParams.count(@state)}
          >
            {ngettext("%{count} domain", "%{count} domains", @info.total)}
          </.list_toolbar>

          <.applied_filters
            state={@state}
            clear_path={domains_path(@current_scope, %{})}
            chips={[
              {gettext("Search"), "q", if(@state.q == "", do: [], else: [@state.q])},
              {gettext("Status"), "status", Enum.map(@state.filters["status"], &status_label/1)}
            ]}
          />

          <div :if={@total == 0} id="no_domains">
            <.empty_state title={gettext("No domains claimed yet.")} icon="hero-globe-alt">
              {gettext("Claim your domain, then verify it with a DNS record.")}
            </.empty_state>
          </div>
          <.empty_state :if={@total > 0 and @info.rows == []} title={gettext("No domains match")}>
            {gettext("Try a different search, or clear the filters.")}
          </.empty_state>

          <.table :if={@info.rows != []} id="domains"
          sort={@state.sort}
          sort_path={&domains_path(@current_scope, ListParams.query(%{@state | sort: &1}))} rows={@info.rows} row_id={&"domain_#{&1.id}"}>
            <:col :let={domain} label={gettext("Domain")} sort="domain">
              <p class="font-semibold">{domain.domain}</p>
              <div :if={not Domain.verified?(domain)} class="mt-1 text-xs text-ink-muted">
                {gettext("Add this DNS TXT record, then verify:")}
                <code class="block break-all">
                  dwarpal-verify={domain.verification_token}
                </code>
              </div>
            </:col>
            <:col :let={domain} label={gettext("Status")} sort="status">
              <.badge :if={Domain.verified?(domain)} variant="success">{gettext("Verified")}</.badge>
              <.badge :if={not Domain.verified?(domain)} variant="neutral">
                {gettext("Pending")}
              </.badge>
            </:col>
            <:col :let={domain} label={gettext("Joining")}>
              <span :if={not Domain.verified?(domain)} class="text-ink-faint">—</span>
              <span :if={Domain.verified?(domain) and domain.auto_join}>
                {gettext("Auto-join as %{role}", role: domain.join_role)}
                <span :if={domain.include_subdomains} class="text-ink-muted">
                  · {gettext("subdomains")}
                </span>
              </span>
              <span :if={Domain.verified?(domain) and not domain.auto_join} class="text-ink-muted">
                {gettext("Off")}
              </span>
            </:col>
            <:action :let={domain}>
              <.row_actions
                id={"domain_actions_#{domain.id}"}
                label={gettext("Actions for %{domain}", domain: domain.domain)}
              >
                <:action
                  :if={not Domain.verified?(domain)}
                  phx-click="verify"
                  phx-value-id={domain.id}
                  variant="primary"
                >
                  {gettext("Verify")}
                </:action>
                <:action
                  :if={Domain.verified?(domain)}
                  phx-click="edit_policy"
                  phx-value-id={domain.id}
                >
                  {gettext("Joining")}
                </:action>
                <:action
                  phx-click="remove"
                  phx-value-id={domain.id}
                  danger
                  data-confirm={gettext("Remove %{domain}?", domain: domain.domain)}
                >
                  {gettext("Remove")}
                </:action>
              </.row_actions>
            </:action>
          </.table>

          <.list_footer
            info={@info}
            path={&domains_path(@current_scope, ListParams.query(@state, &1))}
          />
        </div>

        <%!-- Claiming a domain is one field, so it opens in a drawer. --%>
        <.drawer :if={@drawer == :claim} id="claim_drawer" show on_cancel={JS.push("cancel")}>
          <:title>{gettext("Claim domain")}</:title>
          <form id="claim_form" phx-submit="claim" class="space-y-4">
            <.input
              name="domain"
              value=""
              type="text"
              label={gettext("Domain")}
              placeholder="example.com"
              phx-mounted={JS.focus()}
            />
            <p :if={@claim_error} role="alert" class="text-sm text-danger">{@claim_error}</p>
            <div class="flex gap-2">
              <.button phx-disable-with={gettext("Claiming...")} variant="primary">
                {gettext("Claim domain")}
              </.button>
              <button type="button" phx-click="cancel" class={button_class("outline")}>
                {gettext("Cancel")}
              </button>
            </div>
          </form>
        </.drawer>

        <.drawer
          :if={match?({:policy, _}, @drawer)}
          id="policy_drawer"
          show
          on_cancel={JS.push("cancel")}
        >
          <:title>{gettext("Joining")}</:title>
          <% {:policy, domain} = @drawer %>
          <p class="mb-4 text-sm text-ink-muted">{domain.domain}</p>
          <form id={"policy_#{domain.id}"} phx-submit="save_policy" class="space-y-4">
            <input type="hidden" name="domain_id" value={domain.id} />
            <label class="flex items-center gap-2.5 text-sm">
              <input
                type="checkbox"
                name="auto_join"
                checked={domain.auto_join}
                class="size-[18px] rounded-[4px] accent-primary"
              />
              {gettext("Auto-join")}
            </label>
            <label class="flex items-center gap-2.5 text-sm">
              <input
                type="checkbox"
                name="include_subdomains"
                checked={domain.include_subdomains}
                class="size-[18px] rounded-[4px] accent-primary"
              />
              {gettext("Include subdomains")}
            </label>
            <.input
              name="join_role"
              type="select"
              label={gettext("Role")}
              value={domain.join_role}
              options={@roles}
            />
            <div class="flex gap-2">
              <.button variant="primary">{gettext("Save")}</.button>
              <button type="button" phx-click="cancel" class={button_class("outline")}>
                {gettext("Cancel")}
              </button>
            </div>
          </form>
        </.drawer>

        <.drawer id="domain_filters_drawer">
          <:title>{gettext("Filters")}</:title>
          <form id="domain_filters" phx-submit="apply_filters">
            <.choice_group
              name="status[]"
              label={gettext("Status")}
              multiple
              hint={gettext("Select one or more")}
              options={[{gettext("Verified"), "verified"}, {gettext("Pending"), "pending"}]}
              selected={@state.filters["status"]}
            />
            <.filter_actions
              drawer="domain_filters_drawer"
              reset_path={domains_path(@current_scope, %{})}
            />
          </form>
        </.drawer>
      </.settings_shell>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    # Roles a domain joiner may get: ones the actor can grant, never owner.
    roles =
      for name <- Permissions.role_names(),
          name != "owner",
          Permissions.subset?(Permissions.for_roles([name]), scope.permissions),
          do: name

    {:ok,
     socket
     |> assign(roles: roles, enabled: Domains.enabled?(), drawer: nil, claim_error: nil)}
  end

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

  def handle_event("edit_policy", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.all, &(&1.id == id)) do
      nil -> {:noreply, socket}
      domain -> {:noreply, assign(socket, drawer: {:policy, domain})}
    end
  end

  def handle_event("claim", %{"domain" => domain}, socket) do
    case Domains.claim_domain(socket.assigns.current_scope, domain) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(drawer: nil)
         |> put_flash(:info, gettext("Domain claimed."))
         |> load()}

      {:error, reason} ->
        {:noreply, assign(socket, claim_error: message(reason))}
    end
  end

  def handle_event("verify", %{"id" => id}, socket) do
    case Domains.verify_domain(socket.assigns.current_scope, id) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, gettext("Domain verified.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("save_policy", params, socket) do
    %{"domain_id" => id} = params

    opts = [
      auto_join: params["auto_join"] == "on",
      include_subdomains: params["include_subdomains"] == "on",
      join_role: params["join_role"]
    ]

    case Domains.set_policy(socket.assigns.current_scope, id, opts) do
      {:ok, _} ->
        {:noreply, socket |> assign(drawer: nil) |> put_flash(:info, gettext("Saved.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> assign(drawer: nil) |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("remove", %{"id" => id}, socket) do
    case Domains.remove_domain(socket.assigns.current_scope, id) do
      :ok -> {:noreply, socket |> put_flash(:info, gettext("Domain removed.")) |> load()}
      {:error, reason} -> {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  defp move(socket, kind, params) do
    push_patch(socket,
      to:
        domains_path(
          socket.assigns.current_scope,
          ListParams.next_query(socket.assigns.state, kind, params)
        )
    )
  end

  defp sort_keys do
    %{
      "domain" => & &1.domain,
      "status" => &Domain.verified?/1
    }
  end

  defp load(socket) do
    %{state: state} = socket.assigns

    all =
      case Domains.list(socket.assigns.current_scope) do
        {:ok, domains} -> domains
        {:error, _} -> []
      end

    assign(socket,
      all: all,
      total: length(all),
      info: ListParams.paginate(matching(all, state), state.page, @per_page)
    )
  end

  @doc false
  # The domains that match the search and filters, in order.
  def matching(domains, state) do
    domains
    |> Enum.filter(fn domain ->
      (state.q == "" or String.contains?(domain.domain, String.downcase(state.q))) and
        (state.filters["status"] == [] or
           if(Domain.verified?(domain), do: "verified", else: "pending") in state.filters[
             "status"
           ])
    end)
    |> ListParams.sort_rows(state.sort, sort_keys())
  end

  defp status_label("verified"), do: gettext("Verified")
  defp status_label("pending"), do: gettext("Pending")

  defp domains_path(scope, query),
    do: ListParams.path(Workspaces.path(scope.workspace, "/domains"), query)

  defp message(:disabled), do: gettext("Join-by-domain is switched off for this site.")
  defp message(:invalid_domain), do: gettext("Enter a valid domain, like example.com.")
  defp message(:blocked_domain), do: gettext("Public email providers cannot be claimed.")
  defp message(:taken), do: gettext("Another workspace has already verified that domain.")
  defp message(:dns_unverified), do: gettext("The DNS TXT record was not found yet. Try again.")
  defp message(:owner_role), do: gettext("Domain joiners cannot be made owners.")
  defp message(:unknown_role), do: gettext("Unknown role.")
  defp message(:forbidden), do: gettext("You cannot manage domains.")
  defp message(_), do: gettext("That did not work.")
end
