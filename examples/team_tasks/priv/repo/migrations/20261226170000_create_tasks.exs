defmodule TeamTasks.Repo.Migrations.CreateTasks do
  use Ecto.Migration

  def change do
    create table(:tasks, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :title, :string, null: false
      add :done, :boolean, null: false, default: false

      timestamps(type: :utc_datetime_usec)
    end

    create index(:tasks, [:workspace_id, :inserted_at])

    # The database itself hides other workspaces' tasks.
    Dwarpal.Migration.enable_rls(:tasks)
  end
end
