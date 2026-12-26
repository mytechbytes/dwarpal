defmodule Guestbook.Repo.Migrations.DwarpalV1UsersLockout do
  use Ecto.Migration

  # Named to run after the users table exists.
  def change do
    alter table(:dwarpal_users) do
      add :failed_attempts, :integer, null: false, default: 0
      add :locked_until, :utc_datetime
    end
  end
end
