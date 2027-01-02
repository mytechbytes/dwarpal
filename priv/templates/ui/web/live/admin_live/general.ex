defmodule @@WEB_MODULE@@.AdminLive.General do
  @moduledoc """
  The site's details, the announcement to everyone, and the app's own runtime
  settings. Needs `platform_settings:manage`.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Admin, Announcements, Settings, Site, SocialLinks}
  alias @@WEB_MODULE@@.AppShell

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_settings:manage"}})

  @impl true
  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("General")}
        <:subtitle>{gettext("What the platform says about itself. All optional.")}</:subtitle>
      </.header>

      <.card class="max-w-2xl">
        <:title>{gettext("Site")}</:title>
        <form id="site_form" phx-submit="site" class="space-y-3">
          <.input
            :for={{key, label, type} <- site_fields()}
            id={"site_#{key}"}
            name={"site[#{key}]"}
            value={@site[key]}
            type={type}
            label={label}
          />
          <.button variant="primary">{gettext("Save")}</.button>
        </form>
      </.card>

      <.card id="social_links" class="max-w-2xl">
        <:title>{gettext("Social links")}</:title>
        <form id="social_form" phx-submit="social" class="space-y-3">
          <.input
            :for={{network, label} <- SocialLinks.networks()}
            id={"social_input_#{network}"}
            name={"social[#{network}]"}
            value={@social[network]}
            type="url"
            label={label}
          />
          <.button variant="primary">{gettext("Save")}</.button>
        </form>
        <p class="text-xs text-ink-muted">{gettext("Only the links you fill in are shown.")}</p>
      </.card>

      <.card id="announcement" class="max-w-2xl">
        <:title>{gettext("Announcement")}</:title>
        <form id="announcement_form" phx-submit="announce" class="space-y-3">
          <.input
            id="announcement_message"
            name="message"
            value={@announcement}
            type="textarea"
            maxlength="500"
            label={gettext("Shown to everyone who is signed in")}
          />
          <.button variant="primary">{gettext("Save")}</.button>
        </form>
        <p class="text-xs text-ink-muted">{gettext("Save it empty to take it down.")}</p>
      </.card>

      <.card :if={@own != []} id="app_settings" class="max-w-2xl">
        <:title>{gettext("App settings")}</:title>
        <form
          :for={setting <- @own}
          id={"setting_#{setting.id}"}
          phx-submit="setting"
          class="flex flex-wrap items-end gap-3"
        >
          <input type="hidden" name="key" value={setting.key} />
          <div class="min-w-0 flex-1">
            <.input
              id={"value_#{setting.id}"}
              name="value"
              value={setting.value}
              type={setting.input}
              label={setting.key}
            />
          </div>
          <.button>{gettext("Save")}</.button>
        </form>
      </.card>
    </AppShell.admin>
    """
  end

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(page_title: gettext("General")) |> load()}

  @impl true
  def handle_event("site", %{"site" => params}, socket) do
    results =
      for {key, _label, _type} <- site_fields(), Map.has_key?(params, to_string(key)) do
        save(socket, "site.#{key}", blank(params[to_string(key)]))
      end

    {:noreply, socket |> saved(Enum.all?(results)) |> load()}
  end

  def handle_event("social", %{"social" => params}, socket) do
    results =
      for {network, _label} <- SocialLinks.networks(),
          Map.has_key?(params, to_string(network)) do
        value = params[to_string(network)] |> String.trim() |> blank()
        save(socket, SocialLinks.key(network), value)
      end

    {:noreply, socket |> saved(Enum.all?(results)) |> load()}
  end

  def handle_event("announce", %{"message" => message}, socket) do
    scope = socket.assigns.current_scope

    result =
      if String.trim(message) == "",
        do: Announcements.delete(scope),
        else: Announcements.put(scope, message)

    {:noreply, socket |> saved(result == :ok) |> load()}
  end

  def handle_event("setting", %{"key" => key, "value" => raw}, socket) do
    value = parse(Settings.type(key), raw)

    ok? = value != :invalid and save(socket, key, value)
    {:noreply, socket |> saved(ok?) |> load()}
  end

  # Unchanged values are left alone, so a config default stays a default.
  defp save(socket, key, value) do
    Settings.get(key) == value or
      match?({:ok, _}, Admin.put_setting(socket.assigns.current_scope, key, value))
  end

  defp saved(socket, true), do: put_flash(socket, :info, gettext("Saved."))

  defp saved(socket, false),
    do: put_flash(socket, :error, gettext("Some of that could not be saved. Check the values."))

  defp blank(""), do: nil
  defp blank(value), do: value

  defp parse(_type, ""), do: nil
  defp parse(:boolean, raw), do: raw == "true"

  defp parse(:pos_integer, raw) do
    case Integer.parse(raw) do
      {n, ""} when n > 0 -> n
      _ -> :invalid
    end
  end

  defp parse(_type, raw), do: raw

  defp site_fields do
    [
      {:name, gettext("Name"), "text"},
      {:support_email, gettext("Support email"), "email"},
      {:terms_url, gettext("Terms of service address"), "url"},
      {:privacy_url, gettext("Privacy policy address"), "url"}
    ]
  end

  defp load(socket) do
    own =
      for {key, opts} <- Dwarpal.Config.get(:settings), key = Atom.to_string(key) do
        %{
          key: key,
          id: String.replace(key, ".", "_"),
          value: Settings.get(key),
          input: input_type(opts[:type])
        }
      end

    social =
      Map.new(SocialLinks.networks(), fn {network, _} ->
        {network, Settings.get(SocialLinks.key(network))}
      end)

    assign(socket,
      site: Site.get(),
      social: social,
      announcement: Announcements.get(),
      own: own
    )
  end

  defp input_type(:boolean), do: "checkbox"
  defp input_type(:pos_integer), do: "number"
  defp input_type(:url), do: "url"
  defp input_type(:string), do: "text"
end
