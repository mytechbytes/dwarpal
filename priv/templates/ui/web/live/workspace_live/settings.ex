defmodule @@WEB_MODULE@@.WorkspaceLive.Settings do
  use @@WEB_MODULE@@, :live_view

  # Anyone without this permission gets a 403, and an open page is closed if
  # the user's role changes.
  on_mount {Dwarpal.Auth.LiveHooks, {:require_permission, "settings:edit"}}

  alias Dwarpal.Workspaces

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Workspace settings")}
        <:subtitle>{gettext("Changing the URL name keeps the old address working.")}</:subtitle>
      </.header>

      <.form for={@form} id="workspace_settings_form" phx-change="validate" phx-submit="save">
        <.input field={@form[:name]} type="text" label={gettext("Name")} required />
        <.input field={@form[:slug]} type="text" label={gettext("URL name")} required />
        <.input field={@form[:logo_url]} type="url" label={gettext("Logo URL")} />
        <.input
          field={@form[:locale]}
          type="select"
          label={gettext("Language")}
          options={@locales}
        />
        <.input field={@form[:time_zone]} type="text" label={gettext("Time zone")} />
        <.button phx-disable-with={gettext("Saving...")} class="btn btn-primary">
          {gettext("Save settings")}
        </.button>
      </.form>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(locales: locale_options())
     |> assign_form(Workspaces.change_workspace(socket.assigns.current_scope.workspace))}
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
         |> put_flash(:info, gettext("Settings saved."))
         |> push_navigate(to: Workspaces.path(workspace, "/settings"))}

      {:error, :forbidden} ->
        {:noreply,
         put_flash(socket, :error, gettext("You do not have access to change these settings."))}

      {:error, changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  # How each language is named in its own language.
  @locale_names %{"en" => "English", "hi" => "हिन्दी"}

  defp locale_options do
    for locale <- Dwarpal.Config.get([:profile, :locales]) do
      {Map.get(@locale_names, Dwarpal.Locale.language(locale), locale), locale}
    end
  end

  defp assign_form(socket, changeset),
    do: assign(socket, form: to_form(changeset, as: "workspace"))
end
