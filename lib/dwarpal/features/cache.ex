defmodule Dwarpal.Features.Cache do
  @moduledoc false
  # Owns the ETS table of switched flags, and clears it when another node says
  # one changed. It is filled on the first read, since the repo may not be up
  # when this starts.
  use GenServer

  @table __MODULE__
  @retry :timer.seconds(1)

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def fetch(load) do
    case :ets.lookup(@table, :flags) do
      [{:flags, flags}] ->
        flags

      [] ->
        flags = load.()
        :ets.insert(@table, {:flags, flags})
        flags
    end
  end

  def clear, do: :ets.delete(@table, :flags)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, %{}, {:continue, :subscribe}}
  end

  @impl true
  def handle_continue(:subscribe, state), do: {:noreply, subscribe(state)}

  @impl true
  def handle_info(:retry_subscribe, state), do: {:noreply, subscribe(state)}

  def handle_info({:dwarpal, :features_changed}, state) do
    clear()
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  # The library starts before its host's PubSub, so this is retried.
  defp subscribe(state) do
    with server when server != nil <- Dwarpal.Config.get(:pubsub) do
      try do
        :ok = Phoenix.PubSub.subscribe(server, Dwarpal.Features.topic())
      rescue
        _ -> Process.send_after(self(), :retry_subscribe, @retry)
      end
    end

    state
  end
end
