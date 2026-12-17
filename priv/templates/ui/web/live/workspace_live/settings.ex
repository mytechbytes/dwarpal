defmodule @@WEB_MODULE@@.WorkspaceLive.Settings do
  use @@WEB_MODULE@@, :live_view

  # Anyone without this permission gets a 403, and an open page is closed if
  # the user's role changes.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "settings:edit"}})

  alias Dwarpal.{Settings, Workspaces}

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

      <section :if={@workspace_settings != []} id="workspace_overrides" class="mt-10">
        <h2 class="font-semibold">{gettext("Overrides for this workspace")}</h2>
        <p class="mt-1 text-sm text-base-content/70">
          {gettext("Each replaces the site default for this workspace only.")}
        </p>

        <div
          :for={setting <- @workspace_settings}
          id={"override_#{dom_id(setting.key)}"}
          class="mt-4"
        >
          <form phx-submit="save_override" class="flex flex-wrap items-end gap-3">
            <input type="hidden" name="key" value={setting.key} />
            <.input
              name="value"
              type="number"
              label={setting.key}
              value={to_string(setting.value)}
            />
            <.button class="btn btn-sm btn-primary">{gettext("Save")}</.button>
            <button
              :if={setting.overridden?}
              type="button"
              phx-click="reset_override"
              phx-value-key={setting.key}
              class="btn btn-sm btn-soft"
            >
              {gettext("Use default (%{default})", default: setting.default)}
            </button>
          </form>
          <p class="mt-1 text-xs text-base-content/60">
            <%= if setting.overridden? do %>
              {gettext("Custom for this workspace.")}
            <% else %>
              {gettext("Using the site default.")}
            <% end %>
          </p>
        </div>
      </section>

      <section :if={@can_export} id="export" class="mt-10">
        <h2 class="font-semibold text-base-content">{gettext("Export workspace data")}</h2>
        <p class="mt-1 text-sm text-base-content/70">
          {gettext(
            "Download a JSON file with this workspace's members, roles, settings, domains, apps, invitations and app data."
          )}
        </p>
        <.link
          id="export_workspace"
          href={Workspaces.path(@current_scope.workspace, "/settings/export")}
          download
          class="btn btn-sm btn-soft mt-3"
        >
          {gettext("Download workspace data")}
        </.link>
      </section>

      <.can scope={@current_scope} permission="workspace:delete">
        <section id="danger_zone" class="mt-10 rounded-box border border-error/40 p-4">
          <h2 class="font-semibold text-base-content">{gettext("Delete workspace")}</h2>
          <p class="mt-1 text-sm text-base-content/70">
            {gettext(
              "The workspace is hidden at once and permanently removed after the retention period. You can restore it before then from your workspace list."
            )}
          </p>
          <button
            id="delete_workspace"
            phx-click="delete"
            data-confirm={gettext("Delete %{name}?", name: @current_scope.workspace.name)}
            class="btn btn-sm btn-error mt-3"
          >
            {gettext("Delete workspace")}
          </button>
        </section>
      </.can>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(locales: locale_options())
     |> assign(workspace_settings: Settings.describe(socket.assigns.current_scope))
     |> assign(can_export: can_export?(socket.assigns.current_scope))
     |> assign_form(Workspaces.change_workspace(socket.assigns.current_scope.workspace))}
  end

  # WS-16: only an owner may export, and only while the feature is on.
  defp can_export?(scope) do
    Settings.enabled?("workspace.export_enabled") and
      scope.membership != nil and "owner" in scope.membership.roles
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

  def handle_event("delete", _params, socket) do
    case Workspaces.soft_delete_workspace(socket.assigns.current_scope) do
      {:ok, _workspace} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Workspace deleted. You can restore it from your list."))
         |> push_navigate(to: ~p"/workspaces")}

      {:error, :personal_workspace} ->
        {:noreply, put_flash(socket, :error, gettext("A personal workspace cannot be deleted."))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, gettext("You cannot delete this workspace."))}
    end
  end

  def handle_event("save_override", %{"key" => key, "value" => value}, socket) do
    with {n, ""} <- Integer.parse(String.trim(value)),
         {:ok, _} <- Settings.put(socket.assigns.current_scope, key, n) do
      {:noreply, socket |> put_flash(:info, gettext("Override saved.")) |> refresh_overrides()}
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, gettext("You cannot change these settings."))}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Enter a whole number greater than zero."))}
    end
  end

  def handle_event("reset_override", %{"key" => key}, socket) do
    case Settings.delete(socket.assigns.current_scope, key) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Reverted to the site default."))
         |> refresh_overrides()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not reset that setting."))}
    end
  end

  defp refresh_overrides(socket),
    do: assign(socket, workspace_settings: Settings.describe(socket.assigns.current_scope))

  defp dom_id(key), do: String.replace(key, ".", "-")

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
