defmodule Dwarpal.Settings.Cache do
  @moduledoc """
  Owns the ETS table behind `Dwarpal.Settings` and, when `pubsub` is
  configured, reloads it whenever another node announces a settings change.

  The table is created at boot but not filled then (the repo may not be up
  yet); `Dwarpal.Settings` loads it lazily on the first read. Subscription is
  retried until the host's `Phoenix.PubSub` is running, since a library starts
  before its host.
  """
  use GenServer

  require Logger

  @table Dwarpal.Settings
  @retry :timer.seconds(1)

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, %{subscribed?: false}, {:continue, :subscribe}}
  end

  @impl true
  def handle_continue(:subscribe, state), do: {:noreply, try_subscribe(state)}

  @impl true
  def handle_info(:retry_subscribe, state), do: {:noreply, try_subscribe(state)}

  def handle_info({:dwarpal, :settings_changed}, state) do
    # A database that cannot be read right now must not take the cache down: it
    # keeps what it has, and the next change reloads it.
    try do
      Dwarpal.Settings.reload()
    rescue
      error -> Logger.warning("Dwarpal: could not reload settings: #{Exception.message(error)}")
    catch
      :exit, reason -> Logger.warning("Dwarpal: could not reload settings: #{inspect(reason)}")
    end

    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp try_subscribe(%{subscribed?: true} = state), do: state

  defp try_subscribe(state) do
    case Dwarpal.Config.get(:pubsub) do
      nil ->
        state

      server ->
        try do
          :ok = Phoenix.PubSub.subscribe(server, Dwarpal.Settings.topic())
          %{state | subscribed?: true}
        rescue
          _ ->
            Process.send_after(self(), :retry_subscribe, @retry)
            state
        end
    end
  end
end
