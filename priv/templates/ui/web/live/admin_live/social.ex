defmodule @@WEB_MODULE@@.AdminLive.Social do
  @moduledoc """
  Sign-in with Google or Microsoft. A provider's credentials stay in config; here
  it is only switched on or off. Needs `platform_settings:manage`.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Admin, Settings}
  alias @@WEB_MODULE@@.AppShell

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_settings:manage"}})

  @providers [{"google", "Google", :google}, {"microsoft", "Microsoft", :microsoft}]

  @impl true
  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Social")}
        <:subtitle>{gettext("Sign-in with another account.")}</:subtitle>
      </.header>

      <.card id="social_sign_in" class="max-w-2xl">
        <:title>{gettext("Social sign-in")}</:title>
        <ul class="divide-y divide-line">
          <li :for={provider <- @providers} class="flex items-center justify-between gap-6 py-3">
            <div class="min-w-0">
              <p class="text-sm font-semibold">{provider.name}</p>
              <p :if={provider.configured?} class="text-xs text-ink-muted">
                {gettext("Redirect address:")}
                <span class="break-all font-mono">{provider.callback}</span>
              </p>
              <p :if={!provider.configured?} class="text-xs text-warning">
                {gettext("Set its client id and secret on the server, then restart.")}
              </p>
            </div>
            <AppShell.switch
              id={"provider_#{provider.key}"}
              checked={provider.on?}
              disabled={not provider.configured?}
              label={provider.name}
              phx-click="toggle"
              phx-value-provider={provider.key}
            />
          </li>
        </ul>
      </.card>
    </AppShell.admin>
    """
  end

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(page_title: gettext("Social")) |> load()}

  @impl true
  def handle_event("toggle", %{"provider" => key}, socket) do
    with %{configured?: true, on?: on?} <- Enum.find(socket.assigns.providers, &(&1.key == key)),
         {:ok, _} <-
           Admin.put_setting(socket.assigns.current_scope, "sign_in." <> key, not on?) do
      {:noreply, load(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("That could not be changed."))}
    end
  end

  defp load(socket) do
    providers =
      for {key, name, config} <- @providers do
        credentials = Dwarpal.Config.get(config) || []

        configured? =
          Enum.all?([:client_id, :client_secret], &(credentials[&1] not in [nil, ""]))

        %{
          key: key,
          name: name,
          configured?: configured?,
          on?: Settings.enabled?("sign_in." <> key),
          callback: @@WEB_MODULE@@.Endpoint.url() <> "/auth/#{key}/callback"
        }
      end

    assign(socket, providers: providers)
  end
end
