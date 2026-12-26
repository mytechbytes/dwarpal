defmodule Guestbook.Repo.Migrations.DwarpalV1CreateUsageCounters do
  use Ecto.Migration

  # One row per thing counted, per period (AP-12).
  def change do
    create table(:dwarpal_usage_counters, primary_key: false) do
      add :key, :string, primary_key: true
      add :name, :string, primary_key: true
      # "2026-12-26", "2026-12" or "lifetime".
      add :period, :string, primary_key: true
      # Set when the key is a workspace, so its rows go with it.
      add :workspace_id, :uuid
      add :count, :bigint, null: false, default: 0
      add :updated_at, :utc_datetime, null: false
    end

    create index(:dwarpal_usage_counters, [:updated_at])
  end
end
