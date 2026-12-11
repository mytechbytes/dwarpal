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
             "v1_create_identities",
             "v1_create_workspaces",
             "v1_enable_workspace_rls",
             "v1_link_last_workspace",
             "v1_storage_files",
             "v1_users_lockout",
             "v1_users_platform_roles",
             "v1_users_session_details",
             "v1_workspace_apps",
             "v1_workspace_audit_events",
             "v1_workspace_invitations"
           ]
  end

  test "render/2 renames the module under the host repo" do
    [file | _] = Migrations.files()
    source = Migrations.render(file, MyApp.Repo)

    assert source =~ "defmodule MyApp.Repo.Migrations.DwarpalV1CreateAccounts do"
    refute source =~ "defmodule Dwarpal.Migrations"
    assert source =~ "create table(:dwarpal_users"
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
               "dwarpal_v1_create_identities.exs",
               "dwarpal_v1_create_workspaces.exs",
               "dwarpal_v1_enable_workspace_rls.exs",
               "dwarpal_v1_link_last_workspace.exs",
               "dwarpal_v1_storage_files.exs",
               "dwarpal_v1_users_lockout.exs",
               "dwarpal_v1_users_platform_roles.exs",
               "dwarpal_v1_users_session_details.exs",
               "dwarpal_v1_workspace_apps.exs",
               "dwarpal_v1_workspace_audit_events.exs",
               "dwarpal_v1_workspace_invitations.exs"
             ]

      # Timestamps follow the order the files must run in.
      assert Enum.map(copied, &String.slice(&1, 0, 14)) ==
               copied |> Enum.map(&String.slice(&1, 0, 14)) |> Enum.sort()

      [accounts | _] = copied

      assert File.read!(Path.join(dir, accounts)) =~
               "Dwarpal.TestRepo.Migrations.DwarpalV1CreateAccounts"

      assert_received {:mix_shell, :info, ["* creating" <> _]}
      assert_received {:mix_shell, :info, ["12 migration(s) copied" <> _]}

      GenTask.run(["--migrations-path", dir])
      assert Enum.sort(File.ls!(dir)) == copied
      assert_received {:mix_shell, :info, ["* skipping dwarpal_v1_create_accounts" <> _]}
      assert_received {:mix_shell, :info, ["0 migration(s) copied" <> _]}
    end

    @tag :tmp_dir
    test "creates the destination folder", %{tmp_dir: dir} do
      path = Path.join(dir, "deep/migrations")
      GenTask.run(["--migrations-path", path])
      assert File.dir?(path)
    end
  end
end
