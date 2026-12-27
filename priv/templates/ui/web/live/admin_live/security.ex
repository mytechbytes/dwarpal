defmodule @@WEB_MODULE@@.AdminLive.Security do
  @moduledoc """
  The built-in runtime settings, changed without a deploy: sign-in methods,
  lockout, the audit log and the rest. Needs `platform_settings:manage`.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Admin, Settings}
  alias @@WEB_MODULE@@.AppShell

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_settings:manage"}})

  @impl true
  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Security")}
        <:subtitle>{gettext("These apply to everyone, at once.")}</:subtitle>
      </.header>

      <.card id="security_switches" class="max-w-2xl">
        <:title>{gettext("On and off")}</:title>
        <ul class="divide-y divide-line">
          <li :for={setting <- @switches} class="flex items-center justify-between gap-6 py-3">
            <div>
              <p class="text-sm font-semibold">{setting.label}</p>
              <p :if={setting.unconfigured?} class="text-xs text-warning">
                {gettext("Needs configuration on the server before it works.")}
              </p>
            </div>
            <AppShell.switch
              id={"setting_#{setting.id}"}
              checked={setting.value == true}
              label={setting.label}
              phx-click="toggle"
              phx-value-key={setting.key}
              data-confirm={
                setting.key == "audit.enabled" && setting.value == true &&
                  gettext("Stop recording security events? What happens while off is lost.")
              }
            />
          </li>
        </ul>
      </.card>

      <.card id="security_limits" class="max-w-2xl">
        <:title>{gettext("Limits")}</:title>
        <form
          :for={setting <- @numbers}
          id={"setting_#{setting.id}"}
          phx-submit="number"
          class="flex flex-wrap items-end gap-3"
        >
          <input type="hidden" name="key" value={setting.key} />
          <div class="min-w-0 flex-1">
            <.input
              id={"value_#{setting.id}"}
              name="value"
              value={setting.value}
              type="number"
              min="1"
              label={setting.label}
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
    do: {:ok, socket |> assign(page_title: gettext("Security")) |> load()}

  @impl true
  def handle_event("toggle", %{"key" => key}, socket) do
    case Enum.find(socket.assigns.switches, &(&1.key == key)) do
      nil -> {:noreply, socket}
      setting -> {:noreply, change(socket, key, setting.value != true)}
    end
  end

  def handle_event("number", %{"key" => key, "value" => raw}, socket) do
    with true <- Enum.any?(socket.assigns.numbers, &(&1.key == key)),
         {number, ""} when number > 0 and number <= 1_000_000 <- Integer.parse(raw) do
      {:noreply, socket |> change(key, number) |> put_flash(:info, gettext("Saved."))}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Enter whole numbers in range."))}
    end
  end

  defp change(socket, key, value) do
    case Admin.put_setting(socket.assigns.current_scope, key, value) do
      {:ok, _} -> load(socket)
      _ -> put_flash(socket, :error, gettext("That could not be changed."))
    end
  end

  defp load(socket) do
    settings =
      for {key, label} <- labels() do
        value = Settings.get(key)

        %{
          key: key,
          id: String.replace(key, ".", "_"),
          label: label,
          type: Settings.type(key),
          value: value,
          unconfigured?: value == true and not Settings.enabled?(key)
        }
      end

    {switches, numbers} = Enum.split_with(settings, &(&1.type == :boolean))
    assign(socket, switches: switches, numbers: numbers)
  end

  # Social sign-in, custom roles and the site's details have screens of their own.
  defp labels do
    [
      {"two_factor.enabled", gettext("Two-factor sign-in")},
      {"passkeys.enabled", gettext("Passkeys")},
      {"sso.enabled", gettext("Single sign-on")},
      {"api_tokens.enabled", gettext("Personal API tokens")},
      {"service_tokens.enabled", gettext("Service tokens")},
      {"impersonation.enabled", gettext("Viewing the app as a user")},
      {"domains.enabled", gettext("Verified email domains")},
      {"custom_domains.enabled", gettext("Custom domains")},
      {"account.export_enabled", gettext("People may export their data")},
      {"account.deletion_enabled", gettext("People may delete their account")},
      {"workspace.export_enabled", gettext("Workspaces may export their data")},
      {"email.security_notices.new_device", gettext("Email on a new device")},
      {"email.security_notices.password_change", gettext("Email on a password change")},
      {"audit.enabled", gettext("Audit log")},
      {"audit.store_ip", gettext("Keep IP addresses")},
      {"lockout.max_attempts", gettext("Wrong passwords before an account is locked")},
      {"lockout.duration_minutes", gettext("Minutes it stays locked")},
      {"account.deletion_grace_days", gettext("Days before a deleted account is purged")},
      {"workspace.deleted_retention_days", gettext("Days a deleted workspace is kept")},
      {"api_tokens.refresh_ttl_days", gettext("Days a refresh token lasts")},
      {"invitations.max_bulk_rows", gettext("Most people in one bulk invite")}
    ]
  end
end
