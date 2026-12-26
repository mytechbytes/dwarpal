defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspacePlansStatus do
  use Ecto.Migration

  # Trials and expiry (AP-04). Rows written before this are active with no end.
  def change do
    alter table(:dwarpal_workspace_plans) do
      add :status, :string, null: false, default: "active"
      add :trial_ends_at, :utc_datetime
      add :paid_until, :utc_datetime
      # The last expiry reminder sent (days before), and for which end date.
      add :notice_days, :integer
      add :notice_for, :utc_datetime
    end
  end
end
