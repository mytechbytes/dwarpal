defmodule Guestbook.Repo.Migrations.DwarpalV1CreateIdentities do
  use Ecto.Migration

  def change do
    create table(:dwarpal_identities, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :user_id, references(:dwarpal_users, type: :uuid, on_delete: :delete_all), null: false
      add :provider, :string, null: false
      add :provider_uid, :string, null: false
      add :email, :citext
      add :email_verified, :boolean, null: false, default: false

      timestamps(type: :utc_datetime)
    end

    # One account per provider identity, and one identity per provider per user.
    create unique_index(:dwarpal_identities, [:provider, :provider_uid])
    create unique_index(:dwarpal_identities, [:user_id, :provider])
  end
end
