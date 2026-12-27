defmodule @@WEB_MODULE@@.AdminLive.Features do
  @moduledoc """
  Switching feature flags (FF-06), globally and for one workspace. Needs the
  platform permission `platform_features:manage`.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Features

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_features:manage"}})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Features")}
          <:subtitle>
            {gettext("Switched off for everyone beats any workspace's own setting.")}
          </:subtitle>
          <:actions>
            <.link navigate={~p"/admin/users"} class={button_class(nil)}>{gettext("Users")}</.link>
          </:actions>
        </.header>

        <.empty_state :if={@features == []} title={gettext("No features")}>
          {gettext("This app declares no feature flags.")}
        </.empty_state>

        <section
          :for={feature <- @features}
          id={"feature_#{feature.id}"}
          class="space-y-4 rounded-card border border-line bg-surface p-5"
        >
          <div class="flex flex-wrap items-start justify-between gap-3">
            <div>
              <h2 class="text-base font-semibold">{feature.name}</h2>
              <p :if={feature.description} class="text-sm text-ink-muted">{feature.description}</p>
              <p class="text-xs text-ink-muted">
                {if feature.default,
                  do: gettext("On unless switched off"),
                  else: gettext("Off unless switched on")}
              </p>
            </div>
            <form id={"global_#{feature.id}"} phx-change="global">
              <input type="hidden" name="feature" value={feature.id} />
              <label class="flex items-center gap-2 text-sm">
                <span>{gettext("Everyone")}</span>
                <select name="value" class={control_class()}>
                  {Phoenix.HTML.Form.options_for_select(value_options(), to_value(feature.global))}
                </select>
              </label>
            </form>
          </div>

          <div :if={@workspaces?} class="space-y-3">
            <ul :if={feature.overrides != []} class="divide-y divide-line">
              <li
                :for={{workspace, on?} <- feature.overrides}
                id={"override_#{feature.id}_#{workspace.slug}"}
                class="flex flex-wrap items-center justify-between gap-2 py-2 text-sm"
              >
                <span>
                  {workspace.name}
                  <.badge variant={if on?, do: "success", else: "warning"} class="ml-2">
                    {if on?, do: gettext("On"), else: gettext("Off")}
                  </.badge>
                </span>
                <button
                  type="button"
                  id={"remove_#{feature.id}_#{workspace.slug}"}
                  phx-click="remove"
                  phx-value-feature={feature.id}
                  phx-value-workspace={workspace.id}
                  class={button_class("ghost", "sm")}
                >
                  {gettext("Remove")}
                </button>
              </li>
            </ul>

            <form id={"add_#{feature.id}"} phx-submit="add" class="flex flex-wrap items-center gap-2">
              <input type="hidden" name="feature" value={feature.id} />
              <input
                type="text"
                name="slug"
                required
                aria-label={gettext("Workspace address")}
                placeholder={gettext("Workspace address")}
                class={[control_class(), "w-52"]}
              />
              <select name="value" aria-label={gettext("Setting")} class={[control_class(), "w-28"]}>
                {Phoenix.HTML.Form.options_for_select(
                  [{gettext("On"), "true"}, {gettext("Off"), "false"}],
                  "true"
                )}
              </select>
              <button type="submit" class={button_class("secondary")}>
                {gettext("Set for workspace")}
              </button>
            </form>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    workspaces? = Dwarpal.Tenancy.workspace_screens?(Dwarpal.Tenancy.current())
    {:ok, socket |> assign(workspaces?: workspaces?) |> load()}
  end

  @impl true
  def handle_event("global", %{"feature" => id, "value" => value}, socket),
    do: {:noreply, put(socket, id, from_value(value), [])}

  def handle_event("remove", %{"feature" => id, "workspace" => workspace_id}, socket),
    do: {:noreply, put(socket, id, nil, workspace: workspace_id)}

  def handle_event("add", %{"feature" => id, "slug" => slug, "value" => value}, socket) do
    case Dwarpal.Workspaces.get_workspace_by_slug(String.trim(slug)) do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("No workspace has that address."))}

      workspace ->
        {:noreply, put(socket, id, from_value(value), workspace: workspace)}
    end
  end

  defp put(socket, id, value, opts) do
    case Features.put(socket.assigns.current_scope, id, value, opts) do
      :ok ->
        socket |> put_flash(:info, gettext("Done.")) |> load()

      {:error, :forbidden} ->
        put_flash(socket, :error, gettext("You are not allowed to do that."))
    end
  end

  defp load(socket) do
    features =
      for {id, opts} <- Features.flags() do
        %{
          id: Atom.to_string(id),
          name: Features.name(id),
          description: Features.description(id),
          default: opts[:default],
          global: Features.state(id).global,
          overrides: if(socket.assigns.workspaces?, do: Features.overrides(id), else: [])
        }
      end

    assign(socket, features: features)
  end

  defp value_options,
    do: [{gettext("Default"), "default"}, {gettext("On"), "true"}, {gettext("Off"), "false"}]

  defp to_value(nil), do: "default"
  defp to_value(value), do: to_string(value)

  defp from_value("default"), do: nil
  defp from_value(value), do: value == "true"
end
