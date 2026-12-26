defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceSettings do
  use Ecto.Migration

  # Per-workspace runtime setting overrides (CF-10). A row overrides the global
  # `dwarpal_settings` value of one key for one workspace; a key with no row
  # keeps the global value. Workspace-scoped, so it is RLS-protected and never
  # created in an identity-only (`:none`) app.
  def up do
    create table(:dwarpal_workspace_settings, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :key, :string, null: false
      # Wrapped (`%{"v" => value}`) so a scalar stores in the jsonb column.
      add :value, :map, null: false

      timestamps(type: :utc_datetime)
    end

    # A workspace overrides each key at most once.
    create unique_index(:dwarpal_workspace_settings, [:workspace_id, :key])

    # Written from a workspace scope, read in the system context.
    Dwarpal.Migration.enable_rls(:dwarpal_workspace_settings, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_workspace_settings)
    drop table(:dwarpal_workspace_settings)
  end
end
