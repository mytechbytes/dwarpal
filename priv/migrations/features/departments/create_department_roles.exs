defmodule Dwarpal.Migrations.Features.Departments.CreateDepartmentRoles do
  use Ecto.Migration

  # Roles inside one department, with an optional cap on how many people may
  # hold each ("Project Manager" 1, "QA" 10). Workspace-scoped and RLS-protected.
  def up do
    create table(:dwarpal_department_roles, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :department_id, :uuid, null: false
      add :name, :citext, null: false
      # Null means no limit.
      add :max_members, :integer
      add :archived_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    execute """
            ALTER TABLE dwarpal_department_roles
              ADD CONSTRAINT dwarpal_department_roles_department_fkey
              FOREIGN KEY (workspace_id, department_id)
              REFERENCES dwarpal_departments (workspace_id, id)
            """,
            "ALTER TABLE dwarpal_department_roles DROP CONSTRAINT dwarpal_department_roles_department_fkey"

    create constraint(:dwarpal_department_roles, :dwarpal_department_roles_max_members_positive,
             check: "max_members IS NULL OR max_members > 0"
           )

    # A role name is unique within its department.
    create unique_index(:dwarpal_department_roles, [:department_id, :name])

    # The target of the composite key on department memberships, which makes
    # sure a membership uses a role of its own department and workspace.
    create unique_index(:dwarpal_department_roles, [:workspace_id, :department_id, :id])

    Dwarpal.Migration.enable_rls(:dwarpal_department_roles, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_department_roles)
    drop table(:dwarpal_department_roles)
  end
end
