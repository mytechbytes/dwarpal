defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceMemberAccess do
  use Ecto.Migration

  # The roles a member gets from their departments, the one role they are acting
  # in, and whether their access to the workspace is switched off.
  def change do
    alter table(:dwarpal_memberships) do
      add :inherited_roles, {:array, :string}, null: false, default: []
      add :active_role, :string
      add :login_disabled_at, :utc_datetime
    end
  end
end
