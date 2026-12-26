defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceAuditRls do
  use Ecto.Migration

  # A workspace sees only its own audit events. Account events have no
  # workspace, so only the system context reads them.
  #
  # This is for apps with workspaces only. With no workspaces nothing sets the
  # workspace for a request, so the policy would refuse every audit write from a
  # database role that does not own the table.
  #
  # An app that copied the 0.2.0 migrations already has the policy (it was part
  # of `workspace_audit_events`), so it is dropped first and added again.
  def up do
    execute "DROP POLICY IF EXISTS dwarpal_tenant_isolation ON dwarpal_audit_events"
    Dwarpal.Migration.enable_rls(:dwarpal_audit_events, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_audit_events)
  end
end
