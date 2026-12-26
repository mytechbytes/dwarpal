defmodule TeamTasks.Repo.Migrations.DwarpalV1UsersMetadata do
  use Ecto.Migration

  # A free-form map for the host app's own fields on a user (see
  # `Dwarpal.Metadata`). Never read by Dwarpal itself.
  def change do
    alter table(:dwarpal_users) do
      add :metadata, :map, null: false, default: %{}
    end
  end
end
