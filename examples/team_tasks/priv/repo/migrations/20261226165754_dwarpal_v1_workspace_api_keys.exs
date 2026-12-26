defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceApiKeys do
  use Ecto.Migration

  # Keys a workspace's own servers use (TK-13). A bearer secret is stored
  # hashed; a signing secret encrypted, since it is needed to check signatures.
  def up do
    create table(:dwarpal_api_keys, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :name, :string, null: false
      add :key_id, :string, null: false
      add :mode, :string, null: false
      add :secret_hash, :binary
      add :secret_encrypted, :binary
      add :secret_hint, :string
      add :scopes, {:array, :string}, null: false, default: []
      add :enabled, :boolean, null: false, default: true
      add :expires_at, :utc_datetime
      add :last_used_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_api_keys, [:key_id])
    create unique_index(:dwarpal_api_keys, [:secret_hash])
    create index(:dwarpal_api_keys, [:workspace_id])

    # A request finds its key in the system context, before any workspace.
    Dwarpal.Migration.enable_rls(:dwarpal_api_keys, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_api_keys)
    drop table(:dwarpal_api_keys)
  end
end
