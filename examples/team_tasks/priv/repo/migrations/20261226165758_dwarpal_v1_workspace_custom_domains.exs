defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceCustomDomains do
  use Ecto.Migration

  # Custom routing domains per workspace (WS-06). A row is a hostname a
  # workspace has claimed (e.g. "app.acme.com") so that requests arriving on it
  # resolve to that workspace. A host admits no routing until `verified_at` is
  # set (proved with a DNS TXT record). Workspace-scoped, so it is RLS-protected
  # and never created in an identity-only (`:none`) app. Distinct from
  # `dwarpal_workspace_domains` (IN-04), which matches *email* domains.
  def up do
    create table(:dwarpal_custom_domains, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :host, :string, null: false
      add :verification_token, :string, null: false
      add :verified_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    # A workspace claims a given host at most once.
    create unique_index(:dwarpal_custom_domains, [:workspace_id, :host])

    # Only one workspace may hold a host *verified* — the routing target must be
    # unambiguous. Several may claim it unverified (first to prove control wins).
    create unique_index(:dwarpal_custom_domains, [:host],
             where: "verified_at IS NOT NULL",
             name: :dwarpal_verified_custom_domain_index
           )

    # Resolution reads this by host with no workspace scope, so reads go through
    # the system context; writes come from a workspace scope.
    Dwarpal.Migration.enable_rls(:dwarpal_custom_domains, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_custom_domains)
    drop table(:dwarpal_custom_domains)
  end
end
