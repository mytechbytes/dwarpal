defmodule Dwarpal.RateLimit.ETS do
  @moduledoc """
  The default rate-limit store: fixed-window counters in an ETS table on this
  node. Counts are lost on restart and not shared between nodes. Old windows
  are swept every minute.
  """
  use GenServer

  @behaviour Dwarpal.RateLimit.Store

  @table __MODULE__
  @sweep_every :timer.minutes(1)

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl Dwarpal.RateLimit.Store
  def hit(key, window_ms, limit) do
    now = System.system_time(:millisecond)
    window = div(now, window_ms)
    window_end = (window + 1) * window_ms
    entry = {key, window}

    count = :ets.update_counter(@table, entry, {2, 1}, {entry, 0, window_end})

    if count <= limit, do: {:allow, count}, else: {:deny, window_end - now}
  end

  @doc "Forgets every counter. For tests."
  def reset, do: :ets.delete_all_objects(@table)

  @doc false
  def sweep(now \\ System.system_time(:millisecond)),
    do: :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:<, :"$1", now}], [true]}])

  @impl GenServer
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    schedule()
    {:ok, nil}
  end

  @impl GenServer
  def handle_info(:sweep, state) do
    sweep()
    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :sweep, @sweep_every)
end
