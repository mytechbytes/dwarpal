defmodule TeamTasks.Repo.Migrations.DwarpalV1UsersApiTokensFamily do
  use Ecto.Migration

  # Refresh-token reuse detection (TK-09). A token issued before this has no
  # family id and counts as a family of its own.
  def change do
    alter table(:dwarpal_api_tokens) do
      add :family_id, :uuid
      add :used_at, :utc_datetime
    end

    create index(:dwarpal_api_tokens, [:family_id])
  end
end
