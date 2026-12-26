defmodule TeamTasks.Repo do
  use Ecto.Repo,
    otp_app: :team_tasks,
    adapter: Ecto.Adapters.Postgres
end
