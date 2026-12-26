defmodule TeamTasks.Repo.Migrations.DwarpalV1UsersApiTokens do
  use Ecto.Migration

  # Named to run after the users table exists. Holds API refresh tokens and
  # personal access tokens (AT-02, TK-01), both stored as a SHA-256 hash of the
  # raw value — nothing reversible at rest. Signed access tokens are stateless
  # and have no row here. Rows are removed when the user is.
  def change do
    create table(:dwarpal_api_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :user_id, references(:dwarpal_users, type: :binary_id, on_delete: :delete_all),
        null: false

      add :kind, :string, null: false
      add :hashed_token, :binary, null: false
      add :name, :string
      add :scopes, {:array, :string}, null: false, default: []
      add :expires_at, :utc_datetime, null: false
      add :last_used_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_api_tokens, [:hashed_token])
    create index(:dwarpal_api_tokens, [:user_id])
  end
end
