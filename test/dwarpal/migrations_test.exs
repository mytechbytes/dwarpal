defmodule Dwarpal.MigrationsTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Migrations
  alias Mix.Tasks.Dwarpal.Gen.Migrations, as: GenTask

  @tag :tmp_dir
  test "files/0 lists the shipped migrations in order" do
    assert [first | _] = Migrations.files()
    assert Path.basename(Path.dirname(first)) == "v1"
    assert Migrations.name(first) == "create_accounts"
    assert Migrations.slug(first) == "v1_create_accounts"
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

      assert [file] = File.ls!(dir)
      assert file =~ ~r/^\d{14}_dwarpal_v1_create_accounts\.exs$/

      assert File.read!(Path.join(dir, file)) =~
               "Dwarpal.TestRepo.Migrations.DwarpalV1CreateAccounts"

      assert_received {:mix_shell, :info, ["* creating" <> _]}
      assert_received {:mix_shell, :info, ["1 migration(s) copied" <> _]}

      GenTask.run(["--migrations-path", dir])
      assert File.ls!(dir) == [file]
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
