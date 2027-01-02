defmodule @@WEB_MODULE@@.WorkspaceLive.Settings do
  use @@WEB_MODULE@@, :live_view

  # Anyone without this permission gets a 403, and an open page is closed if
  # the user's role changes.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "settings:edit"}})

  alias Dwarpal.{Settings, SocialLinks, Workspaces}
  alias Phoenix.LiveView.JS

  on_mount({Dwarpal.Auth.LiveHooks, {:require_recent_auth, events: ~w(delete), builtin: true}})

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Workspace settings")}
        <:subtitle>{gettext("Changing the URL name keeps the old address working.")}</:subtitle>
      </.header>

      <.settings_shell scope={@current_scope} active={@live_action}>
        <%= case @live_action do %>
          <% :general -> %>
            {general(assigns)}
          <% :overrides -> %>
            {overrides(assigns)}
          <% :data -> %>
            {data(assigns)}
          <% :danger -> %>
            {danger(assigns)}
        <% end %>
      </.settings_shell>

      <.drawer :if={@drawer == "details"} id="details_drawer" show on_cancel={JS.push("cancel")}>
        <:title>{gettext("Edit workspace details")}</:title>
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
          <div class="flex gap-2 pt-2">
            <.button phx-disable-with={gettext("Saving...")} variant="primary">
              {gettext("Save settings")}
            </.button>
            <button type="button" phx-click="cancel" class={button_class("outline")}>
              {gettext("Cancel")}
            </button>
          </div>
        </.form>
      </.drawer>
    </Layouts.app>
    """
  end

  defp general(assigns) do
    ~H"""
    <.section_card id="workspace_details" title={gettext("Details")} edit="details">
      <dl>
        <.detail label={gettext("Name")}>{@current_scope.workspace.name}</.detail>
        <.detail label={gettext("URL name")}>{@current_scope.workspace.slug}</.detail>
        <.detail label={gettext("Logo URL")}>{@current_scope.workspace.logo_url || "—"}</.detail>
        <.detail label={gettext("Language")}>
          {locale_label(@locales, @current_scope.workspace.locale)}
        </.detail>
        <.detail label={gettext("Time zone")}>{@current_scope.workspace.time_zone || "—"}</.detail>
      </dl>
    </.section_card>

    <section
      id="social_links"
      class="mt-5 rounded-card border border-line bg-surface p-4 shadow-card"
    >
      <h2 class="font-semibold text-ink">{gettext("Social links")}</h2>
      <p class="mt-1 text-sm text-ink-muted">
        {gettext(
          "Shown in this workspace and its invitation emails. Leave them all empty to show the site's links."
        )}
      </p>
      <form id="social_links_form" phx-submit="save_social" class="mt-3 space-y-3">
        <.input
          :for={{network, label} <- SocialLinks.networks()}
          id={"social_input_#{network}"}
          name={"social[#{network}]"}
          value={@social[SocialLinks.key(network)]}
          type="url"
          label={label}
        />
        <.button variant="primary" size="sm">{gettext("Save")}</.button>
      </form>
    </section>

    <section
      :if={Dwarpal.TwoFactorPolicy.available?()}
      id="two_factor_rule"
      class="mt-5 rounded-card border border-line bg-surface p-4 shadow-card"
    >
      <h2 class="font-semibold text-ink">{gettext("Require two-factor authentication")}</h2>
      <form id="two_factor_rule_form" phx-submit="save_two_factor" class="mt-3 space-y-3">
        <.input
          name="who"
          type="select"
          label={gettext("Required of")}
          value={who(@two_factor.roles)}
          options={[
            {gettext("Nobody"), "off"},
            {gettext("Every member"), "all"},
            {gettext("The roles below"), "roles"}
          ]}
        />
        <fieldset class="flex flex-wrap gap-3">
          <legend class="sr-only">{gettext("Roles")}</legend>
          <label :for={role <- @role_names} class="flex items-center gap-2 text-sm">
            <input
              type="checkbox"
              name="roles[]"
              value={role}
              checked={is_list(@two_factor.roles) and role in @two_factor.roles}
              class="size-[18px] rounded-[4px] accent-primary"
            />
            {role}
          </label>
        </fieldset>
        <.input
          name="grace_days"
          type="number"
          min="0"
          max="90"
          label={gettext("Days people have to set it up")}
          value={@two_factor.grace_days}
        />
        <.button variant="primary" size="sm">{gettext("Save")}</.button>
      </form>
    </section>
    """
  end

  defp overrides(assigns) do
    ~H"""
    <section id="workspace_overrides">
      <h2 class="font-semibold">{gettext("Overrides for this workspace")}</h2>
      <p class="mt-1 text-sm text-ink-muted">
        {gettext("Each replaces the site default for this workspace only.")}
      </p>
      <p :if={@workspace_settings == []} class="mt-4 text-sm text-ink-muted">
        {gettext("Nothing here can be overridden.")}
      </p>

      <div
        :for={setting <- @workspace_settings}
        id={"override_#{dom_id(setting.key)}"}
        class="mt-4 rounded-card border border-line bg-surface p-4 shadow-card"
      >
        <form phx-submit="save_override" class="flex flex-wrap items-end gap-3">
          <input type="hidden" name="key" value={setting.key} />
          <.input name="value" type="number" label={setting.key} value={to_string(setting.value)} />
          <.button variant="primary" size="sm">{gettext("Save")}</.button>
          <button
            :if={setting.overridden?}
            type="button"
            phx-click="reset_override"
            phx-value-key={setting.key}
            class={button_class(nil, "sm")}
          >
            {gettext("Use default (%{default})", default: setting.default)}
          </button>
        </form>
        <p class="mt-1 text-xs text-ink-faint">
          <%= if setting.overridden? do %>
            {gettext("Custom for this workspace.")}
          <% else %>
            {gettext("Using the site default.")}
          <% end %>
        </p>
      </div>
    </section>
    """
  end

  defp data(assigns) do
    ~H"""
    <section id="export">
      <h2 class="font-semibold text-ink">{gettext("Export workspace data")}</h2>
      <%= if @can_export do %>
        <p class="mt-1 text-sm text-ink-muted">
          {gettext(
            "Download a JSON file with this workspace's members, roles, settings, domains, apps, invitations and app data."
          )}
        </p>
        <.link
          id="export_workspace"
          href={Workspaces.path(@current_scope.workspace, "/settings/export")}
          download
          class={[button_class(nil, "sm"), "mt-3"]}
        >
          {gettext("Download workspace data")}
        </.link>
      <% else %>
        <p class="mt-1 text-sm text-ink-muted">
          {gettext("Only an owner can export this workspace's data.")}
        </p>
      <% end %>
    </section>
    """
  end

  defp danger(assigns) do
    ~H"""
    <.can scope={@current_scope} permission="workspace:delete">
      <section id="danger_zone" class="rounded-card border border-error/40 p-4">
        <h2 class="font-semibold text-ink">{gettext("Delete workspace")}</h2>
        <p class="mt-1 text-sm text-ink-muted">
          {gettext(
            "The workspace is hidden at once and permanently removed after the retention period. You can restore it before then from your workspace list."
          )}
        </p>
        <button
          id="delete_workspace"
          phx-click="delete"
          data-confirm={gettext("Delete %{name}?", name: @current_scope.workspace.name)}
          class={[button_class("danger", "sm"), "mt-3"]}
        >
          {gettext("Delete workspace")}
        </button>
      </section>
    </.can>
    """
  end

  defp who(:off), do: "off"
  defp who(:all), do: "all"
  defp who(_roles), do: "roles"

  defp locale_label(locales, locale),
    do: Enum.find_value(locales, locale || "—", fn {name, value} -> value == locale && name end)

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(drawer: nil, locales: locale_options())
     |> refresh_overrides()
     |> assign_social()
     |> assign(can_export: can_export?(socket.assigns.current_scope))
     |> assign_two_factor()
     |> assign_form(Workspaces.change_workspace(socket.assigns.current_scope.workspace))}
  end

  defp assign_two_factor(socket) do
    workspace = socket.assigns.current_scope.workspace
    custom = Dwarpal.Roles.permission_table(workspace.id)

    assign(socket,
      two_factor: Dwarpal.TwoFactorPolicy.rule(workspace),
      role_names: Enum.map(Dwarpal.Permissions.role_names() ++ Map.keys(custom), &to_string/1)
    )
  end

  # WS-16: only an owner may export, and only while the feature is on.
  defp can_export?(scope) do
    Settings.enabled?("workspace.export_enabled") and
      Dwarpal.Scope.has_role?(scope, "owner")
  end

  def handle_event("edit", %{"section" => "details"}, socket),
    do: {:noreply, assign(socket, drawer: "details")}

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, drawer: nil)}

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
         |> Dwarpal.Workspaces.Destination.navigate(Workspaces.link(workspace, "/settings"))}

      {:error, :forbidden} ->
        {:noreply,
         put_flash(socket, :error, gettext("You do not have access to change these settings."))}

      {:error, changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  def handle_event("save_social", %{"social" => params}, socket) do
    scope = socket.assigns.current_scope

    results =
      for {network, _label} <- SocialLinks.networks(),
          value = params[to_string(network)],
          value != nil do
        key = SocialLinks.key(network)

        case String.trim(value) do
          "" -> Settings.delete(scope, key)
          url -> Settings.put(scope, key, url)
        end
      end

    flash =
      if Enum.all?(results, &match?({:ok, _}, &1)),
        do: {:info, gettext("Settings saved.")},
        else: {:error, gettext("Some of that could not be saved. Check the values.")}

    {:noreply, socket |> put_flash(elem(flash, 0), elem(flash, 1)) |> assign_social()}
  end

  def handle_event("save_two_factor", params, socket) do
    roles =
      case params["who"] do
        "all" -> :all
        "roles" -> params["roles"] || []
        _ -> :off
      end

    grace =
      case Integer.parse(params["grace_days"] || "") do
        {days, ""} -> days
        _ -> 0
      end

    scope = socket.assigns.current_scope

    case Dwarpal.TwoFactorPolicy.set_rule(scope, roles: roles, grace_days: grace) do
      {:ok, workspace} ->
        {:noreply,
         socket
         |> assign(current_scope: %{scope | workspace: workspace})
         |> assign_two_factor()
         |> put_flash(:info, gettext("Settings saved."))}

      {:error, :enroll_first} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Set up two-factor authentication on your own account first.")
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("That could not be saved."))}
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

  # Social links have a form of their own.
  defp refresh_overrides(socket) do
    settings =
      for setting <- Settings.describe(socket.assigns.current_scope),
          not String.starts_with?(setting.key, "social."),
          do: setting

    assign(socket, workspace_settings: settings)
  end

  defp assign_social(socket),
    do: assign(socket, social: SocialLinks.own(socket.assigns.current_scope.workspace))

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
