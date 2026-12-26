if Code.ensure_loaded?(Oban) do
  defmodule Dwarpal.Maintenance.Worker do
    @moduledoc """
    Runs `Dwarpal.Maintenance.run/0` from Oban (JB-03). Add it to the cron plugin:

        config :my_app, Oban,
          plugins: [
            {Oban.Plugins.Cron, crontab: [{"@daily", Dwarpal.Maintenance.Worker}]}
          ]

    The job succeeds even when a step fails; the failure is logged and the next
    day's run tries again.
    """
    use Oban.Worker, max_attempts: 1

    @impl Oban.Worker
    def perform(%Oban.Job{}) do
      _ = Dwarpal.Maintenance.run()
      :ok
    end
  end
end
