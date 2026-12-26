defmodule Guestbook.Repo.Migrations.DwarpalV1ServiceTokens do
  use Ecto.Migration

  # Service tokens for server-to-server calls (TK-02). They identify a service,
  # not a user, so there is no owner column. Stored as a SHA-256 hash of the raw
  # value — nothing reversible at rest. `expires_at` is nullable: a service token
  # may be non-expiring.
  def change do
    create table(:dwarpal_service_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :hashed_token, :binary, null: false
      add :scopes, {:array, :string}, null: false, default: []
      add :expires_at, :utc_datetime
      add :last_used_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_service_tokens, [:hashed_token])
  end
end
