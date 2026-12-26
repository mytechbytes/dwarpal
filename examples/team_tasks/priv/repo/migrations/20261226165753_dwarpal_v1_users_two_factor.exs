defmodule TeamTasks.Repo.Migrations.DwarpalV1UsersTwoFactor do
  use Ecto.Migration

  # Named to run after the users table exists. Holds each user's two-factor
  # (TOTP) secret, encrypted at rest, and the Argon2 hashes of their one-time
  # recovery codes (ID-12). One row per user; it is removed when the user is.
  def change do
    create table(:dwarpal_user_totps, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :user_id, references(:dwarpal_users, type: :binary_id, on_delete: :delete_all),
        null: false

      add :secret, :binary, null: false
      add :recovery_hashes, {:array, :string}, null: false, default: []
      add :confirmed_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_user_totps, [:user_id])
  end
end
