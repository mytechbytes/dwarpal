defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceFeatureFlagsRls do
  use Ecto.Migration

  # A workspace sees only its own overrides. Dwarpal reads and writes them in
  # the system context.
  def up do
    alter table(:dwarpal_feature_flags) do
      modify :workspace_id,
             references(:dwarpal_workspaces, type: :uuid, on_delete: :delete_all),
             from: :uuid
    end

    Dwarpal.Migration.enable_rls(:dwarpal_feature_flags, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_feature_flags)
    drop constraint(:dwarpal_feature_flags, "dwarpal_feature_flags_workspace_id_fkey")
  end
end
