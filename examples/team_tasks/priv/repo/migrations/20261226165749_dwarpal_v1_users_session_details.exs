defmodule TeamTasks.Repo.Migrations.DwarpalV1UsersSessionDetails do
  use Ecto.Migration

  # Named to run after the tokens table exists. What the user sees on the
  # "your sessions" page, so they can tell their devices apart.
  def change do
    alter table(:dwarpal_user_tokens) do
      add :user_agent, :string, size: 255
      add :ip, :string, size: 45
    end
  end
end
