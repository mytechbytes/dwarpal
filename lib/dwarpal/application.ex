defmodule Dwarpal.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    # CF-02: a wrong key or value stops startup with a clear message.
    Dwarpal.Config.load!()

    Supervisor.start_link(
      [
        Dwarpal.RateLimit.ETS,
        Dwarpal.Settings.Cache,
        Dwarpal.Features.Cache,
        {Task.Supervisor, name: Dwarpal.TaskSupervisor}
      ],
      strategy: :one_for_one,
      name: Dwarpal.Supervisor
    )
  end
end
