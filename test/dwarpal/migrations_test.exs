defmodule Dwarpal.MigrationsTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Migrations
  alias Mix.Tasks.Dwarpal.Gen.Migrations, as: GenTask

  @tag :tmp_dir
  test "files/0 lists the shipped migrations in the order they must run" do
    assert [first, second] = Migrations.files()
    assert Path.basename(Path.dirname(first)) == "v1"
    assert Migrations.name(first) == "create_accounts"
    assert Migrations.slug(first) == "v1_create_accounts"
    assert Migrations.slug(second) == "v1_create_identities"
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

      assert [accounts, identities] = Enum.sort(File.ls!(dir))
      assert accounts =~ ~r/^\d{14}_dwarpal_v1_create_accounts\.exs$/
      assert identities =~ ~r/^\d{14}_dwarpal_v1_create_identities\.exs$/

      # They run in file-name order, and identities reference users.
      assert accounts < identities

      assert File.read!(Path.join(dir, accounts)) =~
               "Dwarpal.TestRepo.Migrations.DwarpalV1CreateAccounts"

      assert File.read!(Path.join(dir, identities)) =~
               "Dwarpal.TestRepo.Migrations.DwarpalV1CreateIdentities"

      assert_received {:mix_shell, :info, ["* creating" <> _]}
      assert_received {:mix_shell, :info, ["2 migration(s) copied" <> _]}

      GenTask.run(["--migrations-path", dir])
      assert Enum.sort(File.ls!(dir)) == [accounts, identities]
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
