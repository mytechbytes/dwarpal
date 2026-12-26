defmodule Guestbook.Repo.Migrations.CreateEntries do
  use Ecto.Migration

  def change do
    create table(:entries, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:dwarpal_users, type: :uuid, on_delete: :delete_all), null: false
      add :body, :string, null: false, size: 500

      timestamps(type: :utc_datetime_usec)
    end

    create index(:entries, [:inserted_at])
  end
end
