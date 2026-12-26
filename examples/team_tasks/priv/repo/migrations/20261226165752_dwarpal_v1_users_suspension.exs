defmodule TeamTasks.Repo.Migrations.DwarpalV1UsersSuspension do
  use Ecto.Migration

  # Named to run after the users table exists. Adds the moment a platform
  # operator suspended the account (AD-02); null means not suspended. A
  # suspended user cannot sign in and their sessions are ended.
  def change do
    alter table(:dwarpal_users) do
      add :suspended_at, :utc_datetime
    end
  end
end
