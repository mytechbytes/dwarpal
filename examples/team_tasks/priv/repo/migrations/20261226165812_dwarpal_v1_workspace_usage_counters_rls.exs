defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceUsageCountersRls do
  use Ecto.Migration

  # A workspace sees only its own counters.
  def up do
    alter table(:dwarpal_usage_counters) do
      modify :workspace_id,
             references(:dwarpal_workspaces, type: :uuid, on_delete: :delete_all),
             from: :uuid
    end

    Dwarpal.Migration.enable_rls(:dwarpal_usage_counters, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_usage_counters)
    drop constraint(:dwarpal_usage_counters, "dwarpal_usage_counters_workspace_id_fkey")
  end
end
