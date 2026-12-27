defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceSsoChecks do
  use Ecto.Migration

  # Whether a workspace trusts its provider's own two-factor, and since when a
  # verified domain's DNS record has been missing.
  def change do
    alter table(:dwarpal_workspace_sso) do
      add :trust_two_factor, :boolean, null: false, default: true
    end

    alter table(:dwarpal_workspace_domains) do
      add :failing_since, :utc_datetime
    end
  end
end
