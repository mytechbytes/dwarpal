defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceRoles do
  use Ecto.Migration

  # Per-workspace custom roles (RP-08). A row is a role a workspace defined for
  # itself, granting the listed permissions, on top of the global config roles.
  # Workspace-scoped, so it is RLS-protected and never created in an
  # identity-only (`:none`) app.
  def up do
    create table(:dwarpal_workspace_roles, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :name, :string, null: false
      add :permissions, {:array, :string}, null: false, default: []

      timestamps(type: :utc_datetime)
    end

    # A role name is unique within a workspace.
    create unique_index(:dwarpal_workspace_roles, [:workspace_id, :name])

    # Written from a workspace scope, read in the system context.
    Dwarpal.Migration.enable_rls(:dwarpal_workspace_roles, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_workspace_roles)
    drop table(:dwarpal_workspace_roles)
  end
end
