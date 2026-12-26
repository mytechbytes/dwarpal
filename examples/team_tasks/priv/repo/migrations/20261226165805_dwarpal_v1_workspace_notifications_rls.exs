defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceNotificationsRls do
  use Ecto.Migration

  # For apps with workspaces: a workspace sees only its own notifications.
  # A person's own list spans workspaces, so Dwarpal reads it in the system
  # context, always filtered by their user id.
  def up do
    alter table(:dwarpal_notifications) do
      modify :workspace_id,
             references(:dwarpal_workspaces, type: :uuid, on_delete: :delete_all),
             from: :uuid
    end

    Dwarpal.Migration.enable_rls(:dwarpal_notifications, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_notifications)
    drop constraint(:dwarpal_notifications, "dwarpal_notifications_workspace_id_fkey")
  end
end
