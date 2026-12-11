defmodule Dwarpal.MigrationTest do
  # Runs a real migration, which needs the shared connection.
  use Dwarpal.DataCase, async: false

  defmodule CreateWidgets do
    use Ecto.Migration

    def up do
      create table(:test_widgets, primary_key: false) do
        add :id, :binary_id, primary_key: true
        add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      end

      Dwarpal.Migration.enable_rls(:test_widgets, force: true)
      Dwarpal.Migration.grant_app_role()
    end

    def down do
      Dwarpal.Migration.disable_rls(:test_widgets)
      drop table(:test_widgets)
    end
  end

  defmodule CreateGadgets do
    use Ecto.Migration

    def up do
      create table(:test_gadgets, primary_key: false) do
        add :id, :binary_id, primary_key: true
        add :owner_workspace, :binary_id, null: false
      end

      Dwarpal.Migration.enable_rls(:test_gadgets, column: :owner_workspace, system: true)
    end

    def down, do: drop(table(:test_gadgets))
  end

  defp rls_state(table) do
    %{rows: rows} =
      TestRepo.query!(
        "SELECT relrowsecurity, relforcerowsecurity FROM pg_class WHERE relname = $1",
        [table]
      )

    case rows do
      [[enabled, forced]] -> {enabled, forced}
      [] -> :no_table
    end
  end

  defp policies(table) do
    %{rows: rows} =
      TestRepo.query!("SELECT policyname, qual FROM pg_policies WHERE tablename = $1", [table])

    rows
  end

  test "enable_rls/2 adds a policy, and disable_rls/2 removes it" do
    Ecto.Migrator.up(TestRepo, 900_001, CreateWidgets, log: false, migration_lock: false)

    assert rls_state("test_widgets") == {true, true}
    assert [["dwarpal_tenant_isolation", qual]] = policies("test_widgets")
    assert qual =~ "workspace_id"
    refute qual =~ "app.system"

    Ecto.Migrator.down(TestRepo, 900_001, CreateWidgets, log: false, migration_lock: false)
    assert rls_state("test_widgets") == :no_table
  end

  test "enable_rls/2 can use another column and let the system context through" do
    Ecto.Migrator.up(TestRepo, 900_002, CreateGadgets, log: false, migration_lock: false)

    assert rls_state("test_gadgets") == {true, false}
    assert [["dwarpal_tenant_isolation", qual]] = policies("test_gadgets")
    assert qual =~ "owner_workspace"
    assert qual =~ "app.system"
  end

  test "Dwarpal's own tables have a policy that lets the system context through" do
    for table <-
          ~w(dwarpal_workspaces dwarpal_memberships dwarpal_workspace_slug_redirects dwarpal_file_cleanups dwarpal_invitations dwarpal_workspace_apps dwarpal_audit_events) do
      assert [["dwarpal_tenant_isolation", qual]] = policies(table)
      assert qual =~ "app.system"
    end

    assert [["dwarpal_tenant_isolation", files_qual]] = policies("dwarpal_files")
    refute files_qual =~ "app.system"
    assert policies("dwarpal_users") == []
  end
end
