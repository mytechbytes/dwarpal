defmodule @@WEB_MODULE@@.WorkspaceLive.CustomDomains do
  use @@WEB_MODULE@@, :live_view

  # Needs members:manage; a user demoted while the page is open is sent away.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "members:manage"}})

  alias Dwarpal.Workspaces
  alias Dwarpal.Workspaces.{CustomDomain, CustomDomains}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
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
        </:actions>
      </.header>

      <p :if={not @enabled} id="custom_domains_disabled" class="mb-6 text-sm text-warning">
        {gettext("Custom domains are switched off for this site.")}
      </p>

      <form id="claim_form" phx-submit="claim" class="mb-8 flex items-end gap-3">
        <.input
          name="host"
          value=""
          type="text"
          label={gettext("Hostname")}
          placeholder="app.example.com"
        />
        <.button phx-disable-with={gettext("Claiming...")} variant="primary">
          {gettext("Claim host")}
        </.button>
      </form>

      <p :if={@domains == []} id="no_custom_domains" class="text-ink-muted">
        {gettext("No custom domains claimed yet.")}
      </p>

      <ul class="space-y-4">
        <li
          :for={domain <- @domains}
          id={"custom_domain_#{domain.id}"}
          class="rounded-card border border-line p-4"
        >
          <div class="flex items-center justify-between">
            <span class="font-semibold">{domain.host}</span>
            <.badge :if={CustomDomain.verified?(domain)} variant="success">
              {gettext("Verified")}
            </.badge>
            <.badge :if={not CustomDomain.verified?(domain)} variant="neutral">
              {gettext("Pending")}
            </.badge>
          </div>

          <div :if={not CustomDomain.verified?(domain)} class="mt-2 text-sm text-ink-muted">
            <p>{gettext("Add this DNS TXT record on the host, then verify:")}</p>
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

          <button
            phx-click="remove"
            phx-value-id={domain.id}
            data-confirm={gettext("Remove %{host}?", host: domain.host)}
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
    {:ok, socket |> assign(enabled: CustomDomains.enabled?()) |> load()}
  end

  def handle_event("claim", %{"host" => host}, socket) do
    case CustomDomains.claim(socket.assigns.current_scope, host) do
      {:ok, _} -> {:noreply, socket |> put_flash(:info, gettext("Host claimed.")) |> load()}
      {:error, reason} -> {:noreply, put_flash(socket, :error, message(reason))}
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

  defp load(socket) do
    case CustomDomains.list(socket.assigns.current_scope) do
      {:ok, domains} -> assign(socket, domains: domains)
      {:error, _} -> assign(socket, domains: [])
    end
  end

  defp message(:disabled), do: gettext("Custom domains are switched off for this site.")
  defp message(:invalid_host), do: gettext("Enter a valid hostname, like app.example.com.")
  defp message(:taken), do: gettext("Another workspace has already verified that host.")
  defp message(:dns_unverified), do: gettext("The DNS TXT record was not found yet. Try again.")
  defp message(:forbidden), do: gettext("You cannot manage custom domains.")
  defp message(_), do: gettext("That did not work.")
end
