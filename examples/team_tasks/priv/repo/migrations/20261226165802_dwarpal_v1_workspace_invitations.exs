defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceInvitations do
  use Ecto.Migration

  # Named to run after the workspace and user tables.
  def up do
    create table(:dwarpal_invitations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :email, :citext, null: false
      add :roles, {:array, :string}, null: false, default: []
      # Only a hash of the emailed token is stored.
      add :token_hash, :binary, null: false
      add :invited_by_id, references(:dwarpal_users, type: :uuid, on_delete: :nilify_all)
      add :expires_at, :utc_datetime, null: false
      add :accepted_at, :utc_datetime
      add :revoked_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dwarpal_invitations, [:token_hash])

    # One open invitation per address in a workspace. Inviting again refreshes it.
    create unique_index(:dwarpal_invitations, [:workspace_id, :email],
             where: "accepted_at IS NULL AND revoked_at IS NULL",
             name: :dwarpal_invitations_open_index
           )

    create index(:dwarpal_invitations, [:email])

    # The accept link is opened before the visitor is in any workspace, so the
    # system context may look invitations up by token.
    Dwarpal.Migration.enable_rls(:dwarpal_invitations, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_invitations)
    drop table(:dwarpal_invitations)
  end
end
