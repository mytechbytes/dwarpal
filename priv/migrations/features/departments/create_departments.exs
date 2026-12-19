defmodule Dwarpal.Migrations.Features.Departments.CreateDepartments do
  use Ecto.Migration

  # Departments: a tree inside a workspace. Workspace-scoped, so it is
  # RLS-protected and never created in an identity-only (`:none`) app.
  #
  # The parent link is a composite foreign key that includes `workspace_id`, so
  # the database rejects a parent in another workspace. It is `NO ACTION`, not
  # `RESTRICT`: Postgres checks that at the end of the statement, so deleting a
  # whole workspace (which cascades to a parent and its children together)
  # still works, while deleting one parent that has children is refused.
  def up do
    create table(:dwarpal_departments, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :parent_id, :uuid
      add :name, :citext, null: false
      add :code, :citext
      add :archived_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    # The target of every composite key that points at a department.
    create unique_index(:dwarpal_departments, [:workspace_id, :id])

    execute """
            ALTER TABLE dwarpal_departments
              ADD CONSTRAINT dwarpal_departments_parent_fkey
              FOREIGN KEY (workspace_id, parent_id)
              REFERENCES dwarpal_departments (workspace_id, id)
            """,
            "ALTER TABLE dwarpal_departments DROP CONSTRAINT dwarpal_departments_parent_fkey"

    create constraint(:dwarpal_departments, :dwarpal_departments_not_own_parent,
             check: "parent_id IS NULL OR parent_id <> id"
           )

    # A name is unique among siblings, and a code is unique in a workspace.
    create unique_index(:dwarpal_departments, [:workspace_id, :parent_id, :name],
             where: "parent_id IS NOT NULL",
             name: :dwarpal_departments_sibling_name_index
           )

    create unique_index(:dwarpal_departments, [:workspace_id, :name],
             where: "parent_id IS NULL",
             name: :dwarpal_departments_root_name_index
           )

    create unique_index(:dwarpal_departments, [:workspace_id, :code],
             where: "code IS NOT NULL",
             name: :dwarpal_departments_code_index
           )

    create index(:dwarpal_departments, [:workspace_id, :parent_id])

    Dwarpal.Migration.enable_rls(:dwarpal_departments, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_departments)
    drop table(:dwarpal_departments)
  end
end
