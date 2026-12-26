defmodule Guestbook.Repo.Migrations.DwarpalV1CreateAccounts do
  use Ecto.Migration

  def change do
    execute "CREATE EXTENSION IF NOT EXISTS citext", ""

    create table(:dwarpal_users, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :email, :citext, null: false
      add :hashed_password, :string
      add :confirmed_at, :utc_datetime
      add :name, :string
      add :avatar_url, :string
      add :locale, :string, null: false
      add :time_zone, :string, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_users, [:email])

    create table(:dwarpal_user_tokens, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :user_id, references(:dwarpal_users, type: :uuid, on_delete: :delete_all), null: false
      add :token, :binary, null: false
      add :context, :string, null: false
      add :sent_to, :string
      add :remember_me, :boolean, null: false, default: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:dwarpal_user_tokens, [:user_id])
    create unique_index(:dwarpal_user_tokens, [:context, :token])
  end
end
