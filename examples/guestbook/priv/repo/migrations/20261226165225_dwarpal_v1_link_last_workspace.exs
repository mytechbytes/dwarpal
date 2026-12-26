defmodule Guestbook.Repo.Migrations.DwarpalV1LinkLastWorkspace do
  use Ecto.Migration

  def change do
    # A plain column, so an app with no workspaces has the same users table.
    # `workspace_foreign_keys` adds the foreign key when workspaces are installed.
    alter table(:dwarpal_users) do
      add :last_workspace_id, :uuid
    end
  end
end
