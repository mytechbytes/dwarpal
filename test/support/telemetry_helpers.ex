defmodule Dwarpal.TelemetryHelpers do
  @moduledoc """
  Collects Dwarpal telemetry events sent by the test's own process, so tests
  running in parallel do not see each other's events.
  """
  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "Listens for `events` (paths without `:dwarpal`). Read them with `assert_received {:telemetry, path, measurements, metadata}`."
  def capture(events) do
    parent = self()
    id = "capture-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      id,
      Enum.map(events, &[:dwarpal | &1]),
      fn [:dwarpal | path], measurements, metadata, _ ->
        if self() == parent, do: send(parent, {:telemetry, path, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end
end
