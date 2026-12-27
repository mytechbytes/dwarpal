defmodule Dwarpal.Web.AppHooks do
  @moduledoc false
  # Runs the app's own `on_mount` hooks on every screen of the package, after
  # the session's: `config :dwarpal, web: [on_mount: [MyAppWeb.FeatureGate]]`.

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
