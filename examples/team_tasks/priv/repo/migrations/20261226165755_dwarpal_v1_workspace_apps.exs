defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceApps do
  use Ecto.Migration

  # Named to run after the workspace and user tables.
  def up do
    # Only a choice someone made is stored. A workspace with no row for an app
    # gets the app's `default` from config, so a new app needs no backfill.
    create table(:dwarpal_workspace_apps, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :app, :string, null: false
      add :enabled, :boolean, null: false
      add :updated_by_id, references(:dwarpal_users, type: :uuid, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_workspace_apps, [:workspace_id, :app])

    # Read while loading a user's scope, before a workspace is chosen.
    Dwarpal.Migration.enable_rls(:dwarpal_workspace_apps, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_workspace_apps)
    drop table(:dwarpal_workspace_apps)
  end
end
