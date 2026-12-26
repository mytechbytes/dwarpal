defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceLifecycle do
  use Ecto.Migration

  # Workspace lifecycle (WS-10, CF-08): a status for suspend/restore and a
  # soft-delete timestamp. A soft-deleted workspace is hidden until it is
  # restored or purged after the retention period.
  def change do
    alter table(:dwarpal_workspaces) do
      add :status, :string, null: false, default: "active"
      add :deleted_at, :utc_datetime
    end

    # The purge job scans for due soft-deletes.
    create index(:dwarpal_workspaces, [:deleted_at])
  end
end
