defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceDomains do
  use Ecto.Migration

  # Join by verified email domain (IN-04). A workspace claims a domain, proves
  # control with a DNS TXT record, and may then auto-admit accounts whose
  # verified email is at that domain.
  def up do
    create table(:dwarpal_workspace_domains, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :domain, :string, null: false
      add :verification_token, :string, null: false
      add :verified_at, :utc_datetime
      add :auto_join, :boolean, null: false, default: false
      add :join_role, :string, null: false, default: "member"
      add :include_subdomains, :boolean, null: false, default: false

      timestamps(type: :utc_datetime)
    end

    # A workspace claims each domain once.
    create unique_index(:dwarpal_workspace_domains, [:workspace_id, :domain])

    # A verified domain belongs to exactly one workspace, so it can never admit
    # into two (IN-04 D4). Unverified claims do not collide.
    create unique_index(:dwarpal_workspace_domains, [:domain],
             where: "verified_at IS NOT NULL",
             name: :dwarpal_verified_domain_index
           )

    # Matched at sign-in, across workspaces, in the system context.
    Dwarpal.Migration.enable_rls(:dwarpal_workspace_domains, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_workspace_domains)
    drop table(:dwarpal_workspace_domains)
  end
end
