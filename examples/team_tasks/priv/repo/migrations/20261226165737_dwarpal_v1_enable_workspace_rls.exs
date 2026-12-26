defmodule TeamTasks.Repo.Migrations.DwarpalV1EnableWorkspaceRls do
  use Ecto.Migration

  # Workspaces, memberships and slug redirects belong to a workspace, so they
  # get row-level security. Users, tokens and identities do not: sign-in
  # happens before a workspace is known.
  def up do
    Dwarpal.Migration.create_app_role()

    Dwarpal.Migration.enable_rls(:dwarpal_workspaces, column: :id, system: true)
    Dwarpal.Migration.enable_rls(:dwarpal_memberships, system: true)
    Dwarpal.Migration.enable_rls(:dwarpal_workspace_slug_redirects, system: true)

    Dwarpal.Migration.grant_app_role()
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_workspace_slug_redirects)
    Dwarpal.Migration.disable_rls(:dwarpal_memberships)
    Dwarpal.Migration.disable_rls(:dwarpal_workspaces)
  end
end
