defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceForeignKeys do
  use Ecto.Migration

  # Two core tables point at workspaces, which only exist when workspaces are
  # installed. They are plain columns in the core migrations, and this adds
  # the foreign keys. Named to run after the workspace and audit tables.
  #
  # An app that copied the 0.1.0 migrations already has both keys, so each one
  # is added only when it is missing.
  def up do
    add_key(
      "dwarpal_audit_events",
      "dwarpal_audit_events_workspace_id_fkey",
      "workspace_id",
      "SET NULL"
    )

    add_key(
      "dwarpal_users",
      "dwarpal_users_last_workspace_id_fkey",
      "last_workspace_id",
      "SET NULL"
    )
  end

  def down do
    execute "ALTER TABLE dwarpal_users DROP CONSTRAINT IF EXISTS dwarpal_users_last_workspace_id_fkey"

    execute "ALTER TABLE dwarpal_audit_events DROP CONSTRAINT IF EXISTS dwarpal_audit_events_workspace_id_fkey"
  end

  defp add_key(table, name, column, on_delete) do
    execute """
    DO $$
    BEGIN
      IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = '#{name}') THEN
        ALTER TABLE #{table}
          ADD CONSTRAINT #{name} FOREIGN KEY (#{column})
          REFERENCES dwarpal_workspaces (id) ON DELETE #{on_delete};
      END IF;
    END
    $$
    """
  end
end
