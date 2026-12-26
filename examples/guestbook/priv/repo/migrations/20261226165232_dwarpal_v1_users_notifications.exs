defmodule Guestbook.Repo.Migrations.DwarpalV1UsersNotifications do
  use Ecto.Migration

  # In-app notifications (NT-01) and each person's email choices (NT-06).
  def change do
    create table(:dwarpal_notifications, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :user_id, references(:dwarpal_users, type: :uuid, on_delete: :delete_all), null: false
      # Null for a notification that belongs to no workspace. The foreign key
      # and row-level security come with `workspace_notifications_rls`.
      add :workspace_id, :uuid
      add :kind, :string, null: false
      add :title, :string, null: false
      add :body, :text
      add :path, :string
      add :data, :map, null: false, default: %{}
      add :read_at, :utc_datetime

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:dwarpal_notifications, [:user_id, :inserted_at])

    create index(:dwarpal_notifications, [:user_id],
             where: "read_at IS NULL",
             name: :dwarpal_notifications_unread_index
           )

    create index(:dwarpal_notifications, [:read_at])

    create table(:dwarpal_notification_preferences, primary_key: false) do
      add :user_id, references(:dwarpal_users, type: :uuid, on_delete: :delete_all),
        primary_key: true

      add :kind, :string, primary_key: true
      add :email, :boolean, null: false
    end
  end
end
