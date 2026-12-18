defmodule @@WEB_MODULE@@.WorkspaceLive.Apps do
  use @@WEB_MODULE@@, :live_view

  # Needs apps:manage; a user demoted while the page is open is sent away.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "apps:manage"}})

  alias Dwarpal.{Apps, Workspaces}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Apps")}
        <:subtitle>
          {gettext("Switch apps on or off for %{workspace}. Switching one off keeps its data.",
            workspace: @current_scope.workspace.name
          )}
        </:subtitle>
        <:actions>
          <.link navigate={Workspaces.path(@current_scope.workspace)} class={button_class(nil)}>
            {gettext("Back")}
          </.link>
        </:actions>
      </.header>

      <ul class="space-y-2">
        <li
          :for={app <- @apps}
          id={"app_#{app.id}"}
          class="flex items-center justify-between rounded-card border border-line p-4"
        >
          <div>
            <p class="font-semibold">{app.name}</p>
            <p class="text-sm text-ink-muted">
              {if app.enabled?, do: gettext("On"), else: gettext("Off")}
            </p>
          </div>
          <.button
            phx-click="toggle"
            phx-value-id={app.id}
            phx-value-to={to_string(not app.enabled?)}
            variant={if app.enabled?, do: "danger-soft", else: "primary"}
            size="sm"
          >
            {if app.enabled?, do: gettext("Switch off"), else: gettext("Switch on")}
          </.button>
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
        message =
          if app.enabled?,
            do: gettext("%{app} is now on.", app: app.name),
            else: gettext("%{app} is now off.", app: app.name)

        {:noreply, socket |> put_flash(:info, message) |> load()}

      {:error, :forbidden} ->
        {:noreply, socket |> put_flash(:error, gettext("You cannot change apps.")) |> load()}

      {:error, :unknown_app} ->
        {:noreply, socket |> put_flash(:error, gettext("That app does not exist.")) |> load()}

      {:error, :app_not_in_plan} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("This app is not included in the workspace's plan."))
         |> load()}
    end
  end

  defp load(socket), do: assign(socket, apps: Apps.list(socket.assigns.current_scope))
end
