defmodule TeamTasks.Repo.Migrations.DwarpalV1CreateWorkspaces do
  use Ecto.Migration

  def change do
    create table(:dwarpal_workspaces, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :name, :string, null: false
      add :slug, :string, null: false
      add :logo_url, :string
      add :locale, :string, null: false
      add :time_zone, :string, null: false

      # Set only on a user's personal workspace; it makes creating one idempotent.
      add :personal_user_id, references(:dwarpal_users, type: :uuid, on_delete: :delete_all)

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_workspaces, [:slug])
    create unique_index(:dwarpal_workspaces, [:personal_user_id])

    # Old slugs keep working: they redirect to the workspace's current slug.
    create table(:dwarpal_workspace_slug_redirects, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :workspace_id, references(:dwarpal_workspaces, type: :uuid, on_delete: :delete_all),
        null: false

      add :slug, :string, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:dwarpal_workspace_slug_redirects, [:slug])
    create index(:dwarpal_workspace_slug_redirects, [:workspace_id])

    create table(:dwarpal_memberships, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :workspace_id, references(:dwarpal_workspaces, type: :uuid, on_delete: :delete_all),
        null: false

      add :user_id, references(:dwarpal_users, type: :uuid, on_delete: :delete_all), null: false
      add :roles, {:array, :string}, null: false, default: []

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_memberships, [:workspace_id, :user_id])
    create index(:dwarpal_memberships, [:user_id])
  end
end
