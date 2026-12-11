defmodule Dwarpal.Migrations.V1.WorkspaceAuditEvents do
  use Ecto.Migration

  # Named to run after the workspace and user tables.
  def up do
    create table(:dwarpal_audit_events, primary_key: false) do
      add :id, :uuid, primary_key: true
      # Null for account events such as a failed sign-in. Kept (not deleted)
      # when a workspace is removed. A plain column here, so an app with no
      # workspaces can use the audit log; `workspace_foreign_keys` adds the
      # foreign key when workspaces are installed.
      add :workspace_id, :uuid
      add :actor_id, references(:dwarpal_users, type: :uuid, on_delete: :nilify_all)
      add :action, :string, null: false
      add :metadata, :map, null: false, default: %{}
      add :ip, :string

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:dwarpal_audit_events, [:workspace_id, :inserted_at])
    create index(:dwarpal_audit_events, [:actor_id, :inserted_at])
    create index(:dwarpal_audit_events, [:action])

    # A workspace sees only its own events. Account events have no workspace, so
    # only the system context reads them.
    Dwarpal.Migration.enable_rls(:dwarpal_audit_events, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_audit_events)
    drop table(:dwarpal_audit_events)
  end
end
