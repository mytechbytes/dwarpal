defmodule HostApp.Repo.Migrations.DwarpalV1WorkspaceDepartmentsManager do
  use Ecto.Migration

  # Reporting line: each membership has at most one manager, another membership
  # of the same workspace. Named to run before the department memberships,
  # which point at the unique index added here.
  #
  # The key includes `workspace_id`, so a manager in another workspace is
  # refused. `ON DELETE SET NULL (manager_membership_id)` clears only the
  # manager column when the manager leaves; a plain `SET NULL` would also try to
  # null `workspace_id`. The column list needs Postgres 15 or newer.
  def up do
    alter table(:dwarpal_memberships) do
      add :manager_membership_id, :uuid
    end

    # The target of every composite key that points at a membership.
    create unique_index(:dwarpal_memberships, [:workspace_id, :id])

    execute """
            ALTER TABLE dwarpal_memberships
              ADD CONSTRAINT dwarpal_memberships_manager_fkey
              FOREIGN KEY (workspace_id, manager_membership_id)
              REFERENCES dwarpal_memberships (workspace_id, id)
              ON DELETE SET NULL (manager_membership_id)
            """,
            "ALTER TABLE dwarpal_memberships DROP CONSTRAINT dwarpal_memberships_manager_fkey"

    create constraint(:dwarpal_memberships, :dwarpal_memberships_not_own_manager,
             check: "manager_membership_id IS NULL OR manager_membership_id <> id"
           )

    create index(:dwarpal_memberships, [:manager_membership_id])
  end

  def down do
    drop index(:dwarpal_memberships, [:manager_membership_id])
    drop constraint(:dwarpal_memberships, :dwarpal_memberships_not_own_manager)
    execute "ALTER TABLE dwarpal_memberships DROP CONSTRAINT dwarpal_memberships_manager_fkey"
    drop index(:dwarpal_memberships, [:workspace_id, :id])

    alter table(:dwarpal_memberships) do
      remove :manager_membership_id
    end
  end
end
