defmodule Notes.Repo.Migrations.CreateNotes do
  use Ecto.Migration

  def change do
    create table(:notes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :body, :string, null: false, size: 1000

      timestamps(type: :utc_datetime_usec)
    end

    create index(:notes, [:workspace_id, :inserted_at])

    # The database itself hides other people's notes.
    Dwarpal.Migration.enable_rls(:notes)
  end
end
