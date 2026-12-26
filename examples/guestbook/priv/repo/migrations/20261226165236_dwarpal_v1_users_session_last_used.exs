defmodule Guestbook.Repo.Migrations.DwarpalV1UsersSessionLastUsed do
  use Ecto.Migration

  # Named to run after the tokens table exists. When each session was last seen
  # on a request, so the "your sessions" page can show its last activity. It is
  # refreshed at most once every few minutes, not on every request.
  def change do
    alter table(:dwarpal_user_tokens) do
      add :last_used_at, :utc_datetime
    end
  end
end
