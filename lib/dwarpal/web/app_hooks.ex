defmodule Dwarpal.Web.AppHooks do
  @moduledoc false
  # What every screen of the package does on mount.

  alias Phoenix.LiveView

  # An error is about the last attempt, so the next action clears it.
  def on_mount(:clear_stale_errors, _params, _session, socket) do
    clear = fn _event, _params, socket -> {:cont, LiveView.clear_flash(socket, :error)} end
    {:cont, LiveView.attach_hook(socket, :dwarpal_stale_error, :handle_event, clear)}
  end

  # Runs the app's own `on_mount` hooks, after the session's:
  # `config :dwarpal, web: [on_mount: [MyAppWeb.FeatureGate]]`.
  def on_mount(:default, params, session, socket) do
    hooks = Dwarpal.Config.get([:web, :on_mount]) || []

    Enum.reduce_while(hooks, {:cont, socket}, fn hook, {:cont, socket} ->
      {module, argument} =
        case hook do
          {module, argument} -> {module, argument}
          module -> {module, :default}
        end

      case module.on_mount(argument, params, session, socket) do
        {:cont, socket} -> {:cont, {:cont, socket}}
        {:halt, socket} -> {:halt, {:halt, socket}}
      end
    end)
  end
end
