defmodule Guestbook.Repo.Migrations.DwarpalV1CreateFeatureFlags do
  use Ecto.Migration

  # What a platform operator has switched, globally (no workspace) or for one
  # workspace. A flag with no row has its config default.
  def change do
    create table(:dwarpal_feature_flags, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :name, :string, null: false
      add :workspace_id, :uuid
      add :enabled, :boolean, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_feature_flags, [:name],
             where: "workspace_id IS NULL",
             name: :dwarpal_feature_flags_global_index
           )

    create unique_index(:dwarpal_feature_flags, [:name, :workspace_id],
             where: "workspace_id IS NOT NULL",
             name: :dwarpal_feature_flags_workspace_index
           )
  end
end
