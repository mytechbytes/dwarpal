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
        {Task.Supervisor, name: Dwarpal.TaskSupervisor},
        # Its own, so waiting for a commit does not hold up `await_deliveries/1`.
        Supervisor.child_spec({Task.Supervisor, name: Dwarpal.NotificationSupervisor},
          id: Dwarpal.NotificationSupervisor
        )
      ],
      strategy: :one_for_one,
      name: Dwarpal.Supervisor
    )
  end
end
