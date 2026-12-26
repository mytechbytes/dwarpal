defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceTwoFactorRule do
  use Ecto.Migration

  # SE-05. No roles means no rule; "*" means every member.
  def change do
    alter table(:dwarpal_workspaces) do
      add :two_factor_roles, {:array, :string}, null: false, default: []
      add :two_factor_grace_days, :integer, null: false, default: 0
      add :two_factor_since, :utc_datetime
    end
  end
end
