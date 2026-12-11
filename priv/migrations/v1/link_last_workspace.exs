defmodule Dwarpal.Migrations.V1.LinkLastWorkspace do
  use Ecto.Migration

  def change do
    alter table(:dwarpal_users) do
      add :last_workspace_id, references(:dwarpal_workspaces, type: :uuid, on_delete: :nilify_all)
    end
  end
end
