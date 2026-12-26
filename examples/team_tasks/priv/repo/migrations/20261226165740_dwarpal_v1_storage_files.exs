defmodule TeamTasks.Repo.Migrations.DwarpalV1StorageFiles do
  use Ecto.Migration

  # Named so that it runs after the workspace tables it points at.
  def up do
    create table(:dwarpal_files, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :uploaded_by_id, references(:dwarpal_users, type: :uuid, on_delete: :nilify_all)
      add :name, :string, null: false
      add :content_type, :string, null: false
      add :size, :bigint, null: false
      add :checksum, :string, null: false
      add :storage_key, :string, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_files, [:storage_key])
    create index(:dwarpal_files, [:workspace_id, :inserted_at])

    # Objects that could not be deleted from storage, to retry later. The
    # workspace id is kept as plain data: the workspace may be gone by then.
    create table(:dwarpal_file_cleanups, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, :uuid, null: false
      add :storage_key, :string, null: false
      add :attempts, :integer, null: false, default: 0
      add :last_error, :text

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_file_cleanups, [:storage_key])

    Dwarpal.Migration.enable_rls(:dwarpal_files)
    Dwarpal.Migration.enable_rls(:dwarpal_file_cleanups, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_file_cleanups)
    Dwarpal.Migration.disable_rls(:dwarpal_files)
    drop table(:dwarpal_file_cleanups)
    drop table(:dwarpal_files)
  end
end
