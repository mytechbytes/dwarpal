defmodule Dwarpal.Callbacks do
  @moduledoc """
  Hooks for app events (HI-04). The host app sets a module in config and
  implements the callbacks it cares about:

      config :dwarpal, callbacks: MyApp.DwarpalCallbacks

      defmodule MyApp.DwarpalCallbacks do
        @behaviour Dwarpal.Callbacks

        @impl true
        def workspace_created(workspace), do: MyApp.Seeds.for_workspace(workspace)
      end

  A callback that raises is logged and does not undo the event that
  triggered it. Callbacks run in the caller's process, after the change is
  saved.
  """

  require Logger

  @callback workspace_created(workspace :: struct()) :: any()
  @callback member_joined(workspace :: struct(), user :: struct()) :: any()
  @callback member_removed(workspace :: struct(), user :: struct()) :: any()

  @optional_callbacks workspace_created: 1, member_joined: 2, member_removed: 2

  @doc false
  def notify(event, args) when is_atom(event) and is_list(args) do
    with module when not is_nil(module) <- Dwarpal.Config.get(:callbacks),
         true <- Code.ensure_loaded?(module) and function_exported?(module, event, length(args)) do
      try do
        apply(module, event, args)
      rescue
        error ->
          Logger.error(
            "Dwarpal callback #{inspect(module)}.#{event} failed: #{Exception.message(error)}"
          )
      end
    end

    :ok
  end
end
