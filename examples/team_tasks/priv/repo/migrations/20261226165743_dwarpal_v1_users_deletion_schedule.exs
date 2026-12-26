defmodule TeamTasks.Repo.Migrations.DwarpalV1UsersDeletionSchedule do
  use Ecto.Migration

  # Named to run after the users table exists. When a user asks to delete their
  # account, this records when the grace window ends; the row is purged then
  # (ID-16). `nil` means no deletion is scheduled.
  def change do
    alter table(:dwarpal_users) do
      add :deletion_scheduled_at, :utc_datetime
    end
  end
end
