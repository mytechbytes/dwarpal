defmodule Dwarpal.Maintenance.Scheduler do
  @moduledoc """
  Runs `Dwarpal.Maintenance.run/0` once a day in an app without Oban (JB-04).
  Add it after the repo in your supervision tree:

      children = [MyApp.Repo, Dwarpal.Maintenance.Scheduler]

  A database lock lets only one node run it at a time. Options: `:interval`
  (milliseconds between runs, default a day) and `:initial_delay` (before the
  first run, default one minute).
  """
  use GenServer

  require Logger

  # Any constant works, as long as nothing else in the database uses it.
  @lock_key 4_215_870_301

  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "Runs the maintenance now, unless another node is running it."
  @spec run_locked() :: {:ok, Dwarpal.Maintenance.result()} | :locked
  def run_locked do
    repo = Dwarpal.Config.get(:repo)

    # A session lock must be taken and released on one connection.
    repo.checkout(
      fn ->
        case repo.query!("SELECT pg_try_advisory_lock($1)", [@lock_key]) do
          %{rows: [[true]]} ->
            try do
              {:ok, Dwarpal.Maintenance.run()}
            after
              repo.query!("SELECT pg_advisory_unlock($1)", [@lock_key])
            end

          _ ->
            :locked
        end
      end,
      timeout: :infinity
    )
  end

  @impl true
  def init(opts) do
    state = %{interval: Keyword.get(opts, :interval, :timer.hours(24))}
    schedule(Keyword.get(opts, :initial_delay, :timer.minutes(1)))
    {:ok, state}
  end

  @impl true
  def handle_info(:run, state) do
    try do
      run_locked()
    rescue
      error -> Logger.error("Dwarpal maintenance did not run: #{Exception.message(error)}")
    end

    schedule(state.interval)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp schedule(after_ms), do: Process.send_after(self(), :run, after_ms)
end
