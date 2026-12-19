defmodule Dwarpal.Migrations.Features.Departments.CreateDepartmentMemberships do
  use Ecto.Migration

  # Who is in which department, and in which role there. Links a workspace
  # membership to a department and to one of that department's roles. Every
  # link is a composite key that includes `workspace_id`, so nothing can point
  # across workspaces, and the role key includes `department_id`, so a role
  # from another department is refused too.
  #
  # Department and role links are `NO ACTION` (see `WorkspaceDepartments`).
  # The membership link cascades: removing a person from the workspace removes
  # them from every department.
  def up do
    create table(:dwarpal_department_memberships, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :department_id, :uuid, null: false
      add :department_role_id, :uuid, null: false
      add :membership_id, :uuid, null: false
      add :is_primary, :boolean, null: false, default: false

      timestamps(type: :utc_datetime)
    end

    execute """
            ALTER TABLE dwarpal_department_memberships
              ADD CONSTRAINT dwarpal_department_memberships_department_fkey
              FOREIGN KEY (workspace_id, department_id)
              REFERENCES dwarpal_departments (workspace_id, id)
            """,
            "ALTER TABLE dwarpal_department_memberships DROP CONSTRAINT dwarpal_department_memberships_department_fkey"

    execute """
            ALTER TABLE dwarpal_department_memberships
              ADD CONSTRAINT dwarpal_department_memberships_role_fkey
              FOREIGN KEY (workspace_id, department_id, department_role_id)
              REFERENCES dwarpal_department_roles (workspace_id, department_id, id)
            """,
            "ALTER TABLE dwarpal_department_memberships DROP CONSTRAINT dwarpal_department_memberships_role_fkey"

    execute """
            ALTER TABLE dwarpal_department_memberships
              ADD CONSTRAINT dwarpal_department_memberships_membership_fkey
              FOREIGN KEY (workspace_id, membership_id)
              REFERENCES dwarpal_memberships (workspace_id, id)
              ON DELETE CASCADE
            """,
            "ALTER TABLE dwarpal_department_memberships DROP CONSTRAINT dwarpal_department_memberships_membership_fkey"

    # One role per person per department.
    create unique_index(:dwarpal_department_memberships, [:department_id, :membership_id])

    # At most one primary department per person.
    create unique_index(:dwarpal_department_memberships, [:membership_id],
             where: "is_primary",
             name: :dwarpal_department_memberships_primary_index
           )

    create index(:dwarpal_department_memberships, [:membership_id])
    # Counts the holders of a role.
    create index(:dwarpal_department_memberships, [:department_role_id])

    Dwarpal.Migration.enable_rls(:dwarpal_department_memberships, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_department_memberships)
    drop table(:dwarpal_department_memberships)
  end
end
