defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspacePlans do
  use Ecto.Migration

  # Plan limits (AP-03). One row per workspace, written by the host's billing;
  # Dwarpal reads it to enforce seats and apps. A workspace with no row uses the
  # configured default (unlimited unless set). `seats` and `apps` are nullable:
  # null means unlimited / all apps.
  def up do
    create table(:dwarpal_workspace_plans, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :name, :string
      add :seats, :integer
      add :apps, {:array, :string}
      add :quotas, :map, null: false, default: "{}"

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_workspace_plans, [:workspace_id])

    # Billing writes this in the system context; a request reads its own row.
    Dwarpal.Migration.enable_rls(:dwarpal_workspace_plans, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_workspace_plans)
    drop table(:dwarpal_workspace_plans)
  end
end
