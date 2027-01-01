defmodule Dwarpal.MigrationsTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Migrations
  alias Mix.Tasks.Dwarpal.Gen.Migrations, as: GenTask

  @tag :tmp_dir
  test "files/0 lists the shipped migrations in the order they must run" do
    files = Migrations.files()
    assert [first | _] = files
    assert Path.basename(Path.dirname(first)) == "v1"
    assert Migrations.name(first) == "create_accounts"

    # Later files reference tables from earlier ones, so the order matters.
    assert Enum.map(files, &Migrations.slug/1) == [
             "v1_create_accounts",
             "v1_create_feature_flags",
             "v1_create_identities",
             "v1_create_settings",
             "v1_create_usage_counters",
             "v1_create_workspaces",
             "v1_enable_workspace_rls",
             "v1_link_last_workspace",
             "v1_service_tokens",
             "v1_storage_files",
             "v1_users_api_tokens",
             "v1_users_api_tokens_family",
             "v1_users_deletion_schedule",
             "v1_users_lockout",
             "v1_users_metadata",
             "v1_users_notifications",
             "v1_users_optional_time_zone_and_email",
             "v1_users_passkeys",
             "v1_users_platform_roles",
             "v1_users_session_details",
             "v1_users_session_last_used",
             "v1_users_session_proof",
             "v1_users_suspension",
             "v1_users_two_factor",
             "v1_users_two_factor_guard",
             "v1_workspace_api_keys",
             "v1_workspace_apps",
             "v1_workspace_audit_events",
             "v1_workspace_audit_rls",
             "v1_workspace_custom_domains",
             "v1_workspace_custom_domains_live",
             "v1_workspace_domains",
             "v1_workspace_feature_flags_rls",
             "v1_workspace_foreign_keys",
             "v1_workspace_invitations",
             "v1_workspace_lifecycle",
             "v1_workspace_member_access",
             "v1_workspace_metadata",
             "v1_workspace_notifications_rls",
             "v1_workspace_plans",
             "v1_workspace_plans_status",
             "v1_workspace_roles",
             "v1_workspace_settings",
             "v1_workspace_sso",
             "v1_workspace_sso_checks",
             "v1_workspace_two_factor_rule",
             "v1_workspace_usage_counters_rls",
             "v1_workspace_webhooks"
           ]
  end

  test "files/1 lists only the identity migrations when there are no workspaces" do
    slugs = fn mode -> mode |> Migrations.files() |> Enum.map(&Migrations.slug/1) end

    assert slugs.(:none) == [
             "v1_create_accounts",
             "v1_create_feature_flags",
             "v1_create_identities",
             "v1_create_settings",
             "v1_create_usage_counters",
             "v1_link_last_workspace",
             "v1_service_tokens",
             "v1_users_api_tokens",
             "v1_users_api_tokens_family",
             "v1_users_deletion_schedule",
             "v1_users_lockout",
             "v1_users_metadata",
             "v1_users_notifications",
             "v1_users_optional_time_zone_and_email",
             "v1_users_passkeys",
             "v1_users_platform_roles",
             "v1_users_session_details",
             "v1_users_session_last_used",
             "v1_users_session_proof",
             "v1_users_suspension",
             "v1_users_two_factor",
             "v1_users_two_factor_guard",
             "v1_workspace_audit_events"
           ]

    assert slugs.(:personal) == slugs.(:workspaces)
    assert slugs.(:none) -- slugs.(:workspaces) == []
    assert (slugs.(:workspaces) -- slugs.(:none)) |> length() == 25
    assert slugs.(:workspaces) == Enum.sort(slugs.(:workspaces))
  end

  test "no identity migration mentions a workspaces table" do
    for file <- Migrations.files(:none) do
      refute File.read!(file) =~ "references(:dwarpal_workspaces",
             "#{Migrations.slug(file)} points at a table that only workspaces create"

      refute File.read!(file) =~ "workspace_reference"
    end
  end

  describe "the foreign keys the identity migrations leave out" do
    test "exist once workspaces are installed" do
      Ecto.Adapters.SQL.Sandbox.checkout(Dwarpal.TestRepo)

      %{rows: rows} =
        Dwarpal.TestRepo.query!("""
        SELECT conname FROM pg_constraint
        WHERE conname IN ('dwarpal_audit_events_workspace_id_fkey', 'dwarpal_users_last_workspace_id_fkey')
        """)

      assert rows |> List.flatten() |> Enum.sort() == [
               "dwarpal_audit_events_workspace_id_fkey",
               "dwarpal_users_last_workspace_id_fkey"
             ]
    end

    test "are added only when missing, so a copy of 0.1.0 can run the new migration" do
      source = File.read!("priv/migrations/v1/workspace_foreign_keys.exs")
      assert source =~ "IF NOT EXISTS (SELECT 1 FROM pg_constraint"
    end
  end

  test "render/2 renames the module under the host repo" do
    [file | _] = Migrations.files()
    source = Migrations.render(file, MyApp.Repo)

    assert source =~ "defmodule MyApp.Repo.Migrations.DwarpalV1CreateAccounts do"
    refute source =~ "defmodule Dwarpal.Migrations"
    assert source =~ "create table(:dwarpal_users"
  end

  describe "feature migrations" do
    test "are not in files/1: they are copied only with their feature" do
      refute Enum.any?(Migrations.files(), &(&1 =~ "features/"))
    end

    test "feature_files/1 lists the departments migrations in the order they run" do
      names = :departments |> Migrations.feature_files() |> Enum.map(&Migrations.name/1)

      assert names ==
               ~w(create_departments add_member_manager create_department_roles create_department_memberships
                 add_department_granted_roles)

      assert Enum.all?(Migrations.feature_files(:departments), &File.exists?/1)
    end

    test "render_feature/3 renames the module under the host repo" do
      [file | _] = Migrations.feature_files(:departments)
      source = Migrations.render_feature(:departments, file, MyApp.Repo)

      assert source =~ "defmodule MyApp.Repo.Migrations.DepartmentsCreateDepartments do"
      refute source =~ "defmodule Dwarpal.Migrations"
      assert Migrations.feature_slug(:departments, file) == "departments_create_departments"
    end
  end

  describe "mix dwarpal.gen.migrations" do
    setup do
      Mix.shell(Mix.Shell.Process)
      on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
    end

    @tag :tmp_dir
    test "copies migrations once, so it is safe to run again", %{tmp_dir: dir} do
      GenTask.run(["--migrations-path", dir])

      copied = Enum.sort(File.ls!(dir))
      assert length(copied) == length(Migrations.files())

      assert Enum.map(copied, &String.replace(&1, ~r/^\d{14}_/, "")) == [
               "dwarpal_v1_create_accounts.exs",
               "dwarpal_v1_create_feature_flags.exs",
               "dwarpal_v1_create_identities.exs",
               "dwarpal_v1_create_settings.exs",
               "dwarpal_v1_create_usage_counters.exs",
               "dwarpal_v1_create_workspaces.exs",
               "dwarpal_v1_enable_workspace_rls.exs",
               "dwarpal_v1_link_last_workspace.exs",
               "dwarpal_v1_service_tokens.exs",
               "dwarpal_v1_storage_files.exs",
               "dwarpal_v1_users_api_tokens.exs",
               "dwarpal_v1_users_api_tokens_family.exs",
               "dwarpal_v1_users_deletion_schedule.exs",
               "dwarpal_v1_users_lockout.exs",
               "dwarpal_v1_users_metadata.exs",
               "dwarpal_v1_users_notifications.exs",
               "dwarpal_v1_users_optional_time_zone_and_email.exs",
               "dwarpal_v1_users_passkeys.exs",
               "dwarpal_v1_users_platform_roles.exs",
               "dwarpal_v1_users_session_details.exs",
               "dwarpal_v1_users_session_last_used.exs",
               "dwarpal_v1_users_session_proof.exs",
               "dwarpal_v1_users_suspension.exs",
               "dwarpal_v1_users_two_factor.exs",
               "dwarpal_v1_users_two_factor_guard.exs",
               "dwarpal_v1_workspace_api_keys.exs",
               "dwarpal_v1_workspace_apps.exs",
               "dwarpal_v1_workspace_audit_events.exs",
               "dwarpal_v1_workspace_audit_rls.exs",
               "dwarpal_v1_workspace_custom_domains.exs",
               "dwarpal_v1_workspace_custom_domains_live.exs",
               "dwarpal_v1_workspace_domains.exs",
               "dwarpal_v1_workspace_feature_flags_rls.exs",
               "dwarpal_v1_workspace_foreign_keys.exs",
               "dwarpal_v1_workspace_invitations.exs",
               "dwarpal_v1_workspace_lifecycle.exs",
               "dwarpal_v1_workspace_member_access.exs",
               "dwarpal_v1_workspace_metadata.exs",
               "dwarpal_v1_workspace_notifications_rls.exs",
               "dwarpal_v1_workspace_plans.exs",
               "dwarpal_v1_workspace_plans_status.exs",
               "dwarpal_v1_workspace_roles.exs",
               "dwarpal_v1_workspace_settings.exs",
               "dwarpal_v1_workspace_sso.exs",
               "dwarpal_v1_workspace_sso_checks.exs",
               "dwarpal_v1_workspace_two_factor_rule.exs",
               "dwarpal_v1_workspace_usage_counters_rls.exs",
               "dwarpal_v1_workspace_webhooks.exs"
             ]

      # Timestamps follow the order the files must run in.
      assert Enum.map(copied, &String.slice(&1, 0, 14)) ==
               copied |> Enum.map(&String.slice(&1, 0, 14)) |> Enum.sort()

      [accounts | _] = copied

      assert File.read!(Path.join(dir, accounts)) =~
               "Dwarpal.TestRepo.Migrations.DwarpalV1CreateAccounts"

      assert_received {:mix_shell, :info, ["* creating" <> _]}
      assert_received {:mix_shell, :info, ["48 migration(s) copied" <> _]}

      GenTask.run(["--migrations-path", dir])
      assert Enum.sort(File.ls!(dir)) == copied
      assert_received {:mix_shell, :info, ["* skipping dwarpal_v1_create_accounts" <> _]}
      assert_received {:mix_shell, :info, ["0 migration(s) copied" <> _]}
    end

    @tag :tmp_dir
    test "--tenancy none copies only the identity migrations", %{tmp_dir: dir} do
      GenTask.run(["--migrations-path", dir, "--tenancy", "none"])

      copied = dir |> File.ls!() |> Enum.map(&String.replace(&1, ~r/^\d{14}_/, ""))
      assert length(copied) == length(Migrations.files(:none))
      assert "dwarpal_v1_create_accounts.exs" in copied
      refute "dwarpal_v1_create_workspaces.exs" in copied
      refute "dwarpal_v1_workspace_invitations.exs" in copied
      assert_received {:mix_shell, :info, ["23 migration(s) copied" <> _]}
    end

    @tag :tmp_dir
    test "running again with workspaces adds only the rest, in order", %{tmp_dir: dir} do
      GenTask.run(["--migrations-path", dir, "--tenancy", "none"])
      first = Enum.sort(File.ls!(dir))

      GenTask.run(["--migrations-path", dir, "--tenancy", "workspaces"])
      all = Enum.sort(File.ls!(dir))

      assert length(all) == length(Migrations.files(:workspaces))
      assert first -- all == []
      assert_received {:mix_shell, :info, ["23 migration(s) copied" <> _]}

      # The new files are copied after the ones already there.
      added = all -- first

      assert Enum.min(Enum.map(added, &String.slice(&1, 0, 14))) >=
               Enum.max(Enum.map(first, &String.slice(&1, 0, 14)))
    end

    @tag :tmp_dir
    test "--tenancy rejects an unknown mode", %{tmp_dir: dir} do
      assert_raise Mix.Error, ~r/unknown tenancy "teams"/, fn ->
        GenTask.run(["--migrations-path", dir, "--tenancy", "teams"])
      end
    end

    @tag :tmp_dir
    test "creates the destination folder", %{tmp_dir: dir} do
      path = Path.join(dir, "deep/migrations")
      GenTask.run(["--migrations-path", path])
      assert File.dir?(path)
    end
  end
end
