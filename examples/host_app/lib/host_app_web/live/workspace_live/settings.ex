defmodule HostAppWeb.WorkspaceLive.Settings do
  use HostAppWeb, :live_view

  alias Dwarpal.{Scope, Workspaces}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        Workspace settings
        <:subtitle>Changing the URL name keeps the old address working.</:subtitle>
      </.header>

      <.form for={@form} id="workspace_settings_form" phx-change="validate" phx-submit="save">
        <.input field={@form[:name]} type="text" label="Name" required />
        <.input field={@form[:slug]} type="text" label="URL name" required />
        <.input field={@form[:logo_url]} type="url" label="Logo URL" />
        <.input field={@form[:locale]} type="select" label="Language" options={@locales} />
        <.input field={@form[:time_zone]} type="text" label="Time zone" />
        <.button phx-disable-with="Saving..." class="btn btn-primary">Save settings</.button>
      </.form>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    if Scope.permitted?(scope, "settings:edit") do
      {:ok,
       socket
       |> assign(locales: Dwarpal.Config.get([:profile, :locales]))
       |> assign_form(Workspaces.change_workspace(scope.workspace))}
    else
      {:ok,
       socket
       |> put_flash(:error, "You do not have access to the workspace settings.")
       |> push_navigate(to: Workspaces.path(scope.workspace))}
    end
  end

  def handle_event("validate", %{"workspace" => params}, socket) do
    changeset =
      socket.assigns.current_scope.workspace
      |> Workspaces.change_workspace(params)
      |> Map.put(:action, :validate)

    {:noreply, assign_form(socket, changeset)}
  end

  def handle_event("save", %{"workspace" => params}, socket) do
    case Workspaces.update_workspace(socket.assigns.current_scope, params) do
      {:ok, workspace} ->
        # The slug may have changed, so go to the workspace's new address.
        {:noreply,
         socket
         |> put_flash(:info, "Settings saved.")
         |> push_navigate(to: Workspaces.path(workspace, "/settings"))}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "You do not have access to change these settings.")}

      {:error, changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  defp assign_form(socket, changeset),
    do: assign(socket, form: to_form(changeset, as: "workspace"))
end
