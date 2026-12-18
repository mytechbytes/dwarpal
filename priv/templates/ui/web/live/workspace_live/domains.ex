defmodule @@WEB_MODULE@@.WorkspaceLive.Domains do
  use @@WEB_MODULE@@, :live_view

  # Needs members:manage; a user demoted while the page is open is sent away.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "members:manage"}})

  alias Dwarpal.{Permissions, Workspaces}
  alias Dwarpal.Workspaces.{Domain, Domains}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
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
        </:actions>
      </.header>

      <p :if={not @enabled} id="domains_disabled" class="mb-6 text-sm text-warning">
        {gettext("Join-by-domain is switched off for this site.")}
      </p>

      <form id="claim_form" phx-submit="claim" class="mb-8 flex items-end gap-3">
        <.input
          name="domain"
          value=""
          type="text"
          label={gettext("Domain")}
          placeholder="example.com"
        />
        <.button phx-disable-with={gettext("Claiming...")} variant="primary">
          {gettext("Claim domain")}
        </.button>
      </form>

      <p :if={@domains == []} id="no_domains" class="text-ink-muted">
        {gettext("No domains claimed yet.")}
      </p>

      <ul class="space-y-4">
        <li
          :for={domain <- @domains}
          id={"domain_#{domain.id}"}
          class="rounded-card border border-line p-4"
        >
          <div class="flex items-center justify-between">
            <span class="font-semibold">{domain.domain}</span>
            <.badge :if={Domain.verified?(domain)} variant="success">{gettext("Verified")}</.badge>
            <.badge :if={not Domain.verified?(domain)} variant="neutral">{gettext("Pending")}</.badge>
          </div>

          <div :if={not Domain.verified?(domain)} class="mt-2 text-sm text-ink-muted">
            <p>{gettext("Add this DNS TXT record, then verify:")}</p>
            <code class="mt-1 block" phx-no-curly-interpolation>
              dwarpal-verify={domain.verification_token}
            </code>
            <button
              phx-click="verify"
              phx-value-id={domain.id}
              class={[button_class("primary", "sm"), "mt-2"]}
            >
              {gettext("Verify")}
            </button>
          </div>

          <form
            :if={Domain.verified?(domain)}
            id={"policy_#{domain.id}"}
            phx-submit="save_policy"
            class="mt-3 flex flex-wrap items-end gap-3"
          >
            <input type="hidden" name="domain_id" value={domain.id} />
            <label class="inline-flex items-center gap-2">
              <input
                type="checkbox"
                name="auto_join"
                checked={domain.auto_join}
                class="size-[18px] rounded-[4px] accent-primary"
              />
              {gettext("Auto-join")}
            </label>
            <label class="inline-flex items-center gap-2">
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
            <.button variant="primary" size="sm">{gettext("Save")}</.button>
          </form>

          <button
            phx-click="remove"
            phx-value-id={domain.id}
            data-confirm={gettext("Remove %{domain}?", domain: domain.domain)}
            class={[button_class("danger-soft", "sm"), "mt-3"]}
          >
            {gettext("Remove")}
          </button>
        </li>
      </ul>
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

    {:ok, socket |> assign(roles: roles, enabled: Domains.enabled?()) |> load()}
  end

  def handle_event("claim", %{"domain" => domain}, socket) do
    case Domains.claim_domain(socket.assigns.current_scope, domain) do
      {:ok, _} -> {:noreply, socket |> put_flash(:info, gettext("Domain claimed.")) |> load()}
      {:error, reason} -> {:noreply, put_flash(socket, :error, message(reason))}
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
      {:ok, _} -> {:noreply, socket |> put_flash(:info, gettext("Saved.")) |> load()}
      {:error, reason} -> {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("remove", %{"id" => id}, socket) do
    case Domains.remove_domain(socket.assigns.current_scope, id) do
      :ok -> {:noreply, socket |> put_flash(:info, gettext("Domain removed.")) |> load()}
      {:error, reason} -> {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  defp load(socket) do
    case Domains.list(socket.assigns.current_scope) do
      {:ok, domains} -> assign(socket, domains: domains)
      {:error, _} -> assign(socket, domains: [])
    end
  end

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
