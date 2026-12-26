defmodule TeamTasks.Repo.Migrations.DwarpalV1CreateSettings do
  use Ecto.Migration

  # The runtime settings store (`Dwarpal.Settings`). One row per overridden
  # key; a key with no row falls back to the config default. Global and holds
  # no secrets, so an app with no workspaces uses it and it needs no RLS. The
  # per-workspace overlay (a `workspace_id` column) is a later release.
  def up do
    create table(:dwarpal_settings, primary_key: false) do
      add :key, :string, null: false, primary_key: true
      # The value is wrapped (`%{"v" => value}`) so a scalar such as a boolean
      # or an integer stores in the jsonb column alongside maps and lists.
      add :value, :map, null: false

      timestamps(type: :utc_datetime)
    end
  end

  def down do
    drop table(:dwarpal_settings)
  end
end
