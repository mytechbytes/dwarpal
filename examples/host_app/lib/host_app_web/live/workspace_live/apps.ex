defmodule HostAppWeb.WorkspaceLive.Apps do
  use HostAppWeb, :live_view

  # Needs apps:manage; a user demoted while the page is open is sent away.
  on_mount {Dwarpal.Auth.LiveHooks, {:require_permission, "apps:manage"}}

  alias Dwarpal.{Apps, Workspaces}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        Apps
        <:subtitle>
          Switch apps on or off for {@current_scope.workspace.name}. Switching one off keeps its data.
        </:subtitle>
        <:actions>
          <.link navigate={Workspaces.path(@current_scope.workspace)} class="btn btn-soft">
            Back
          </.link>
        </:actions>
      </.header>

      <ul class="space-y-2">
        <li
          :for={app <- @apps}
          id={"app_#{app.id}"}
          class="flex items-center justify-between rounded-box border border-base-300 p-4"
        >
          <div>
            <p class="font-semibold">{app.name}</p>
            <p class="text-sm text-base-content/70">
              {if app.enabled?, do: "On", else: "Off"}
            </p>
          </div>
          <button
            phx-click="toggle"
            phx-value-id={app.id}
            phx-value-to={to_string(not app.enabled?)}
            class={["btn btn-sm", (app.enabled? && "btn-soft btn-error") || "btn-primary"]}
          >
            {if app.enabled?, do: "Switch off", else: "Switch on"}
          </button>
        </li>
      </ul>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket), do: {:ok, load(socket)}

  def handle_event("toggle", %{"id" => id, "to" => to}, socket) do
    scope = socket.assigns.current_scope
    result = if to == "true", do: Apps.enable(scope, id), else: Apps.disable(scope, id)

    case result do
      {:ok, app} ->
        message = "#{app.name} is now #{if app.enabled?, do: "on", else: "off"}."
        {:noreply, socket |> put_flash(:info, message) |> load()}

      {:error, :forbidden} ->
        {:noreply, socket |> put_flash(:error, "You cannot change apps.") |> load()}

      {:error, :unknown_app} ->
        {:noreply, socket |> put_flash(:error, "That app does not exist.") |> load()}
    end
  end

  defp load(socket), do: assign(socket, apps: Apps.list(socket.assigns.current_scope))
end
