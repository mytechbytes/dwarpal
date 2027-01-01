defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceCustomDomainsLive do
  use Ecto.Migration

  # When a verified domain first served a request. Proving a domain in DNS does
  # not give it a certificate or a route, so links wait for this.
  def change do
    alter table(:dwarpal_custom_domains) do
      add :live_at, :utc_datetime
    end
  end
end
