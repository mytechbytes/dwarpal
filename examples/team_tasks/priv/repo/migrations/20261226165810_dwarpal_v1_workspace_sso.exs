defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceSso do
  use Ecto.Migration

  # Enterprise SSO per workspace (ID-14). A workspace points at its OIDC
  # provider; accounts whose verified email is at one of the workspace's
  # verified domains (IN-04) sign in through it. The client secret is stored
  # encrypted (`Dwarpal.Crypto`). Matched at sign-in, across workspaces, in the
  # system context, so it is RLS with `system: true` like the domains table.
  def up do
    create table(:dwarpal_workspace_sso, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :discovery_url, :string, null: false
      add :client_id, :string, null: false
      add :client_secret, :binary
      add :enabled, :boolean, null: false, default: false
      add :enforced, :boolean, null: false, default: false

      timestamps(type: :utc_datetime)
    end

    # One SSO connection per workspace.
    create unique_index(:dwarpal_workspace_sso, [:workspace_id])

    Dwarpal.Migration.enable_rls(:dwarpal_workspace_sso, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_workspace_sso)
    drop table(:dwarpal_workspace_sso)
  end
end
