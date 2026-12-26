defmodule Guestbook.Repo.Migrations.DwarpalV1UsersPasskeys do
  use Ecto.Migration

  # Named to run after the users table exists. Holds each user's registered
  # passkeys (WebAuthn credentials, ID-13): the credential id, the public key,
  # the signature counter and a label. Several rows per user; all are removed
  # when the user is. No secret is stored — a passkey's private key never leaves
  # the authenticator.
  def change do
    create table(:dwarpal_user_passkeys, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :user_id, references(:dwarpal_users, type: :binary_id, on_delete: :delete_all),
        null: false

      add :credential_id, :binary, null: false
      add :public_key, :binary, null: false
      add :sign_count, :bigint, null: false, default: 0
      add :label, :string, null: false
      add :aaguid, :binary
      add :last_used_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    # A credential id is globally unique, so a passkey resolves to one account.
    create unique_index(:dwarpal_user_passkeys, [:credential_id])
    create index(:dwarpal_user_passkeys, [:user_id])
  end
end
