defmodule Mix.Tasks.Dwarpal.Gen.DepartmentsTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Mix.Tasks.Dwarpal.Gen.Departments, as: Task

  setup do
    dir = Path.join(System.tmp_dir!(), "dwarpal_dept_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    Mix.shell(Mix.Shell.IO)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  defp run_in(dir, args, input \\ "") do
    capture_io(input, fn -> File.cd!(dir, fn -> Task.run(args) end) end)
  end

  @args ["--app", "Shop", "--web", "ShopWeb"]

  test "copies the source, the screens and the five migrations", %{dir: dir} do
    output = run_in(dir, @args)

    assert File.exists?(Path.join(dir, "lib/shop/departments.ex"))
    assert File.exists?(Path.join(dir, "lib/shop_web/live/workspace_live/department_show.ex"))

    migrations = File.ls!(Path.join(dir, "priv/repo/migrations"))

    for name <-
          ~w(create_departments add_member_manager create_department_roles create_department_memberships
           add_department_granted_roles) do
      assert Enum.any?(migrations, &String.ends_with?(&1, "_departments_#{name}.exs")), name
    end

    # The four run in the order the tables need: the manager column before the
    # memberships that point at it.
    ordered =
      migrations
      |> Enum.sort()
      |> Enum.filter(&(&1 =~ "_departments_"))
      |> Enum.map(&String.replace(&1, ~r/^\d+_departments_|\.exs$/, ""))

    assert ordered ==
             ~w(create_departments add_member_manager create_department_roles create_department_memberships
           add_department_granted_roles)

    assert output =~ "mix ecto.migrate"
    assert output =~ "departments:manage"
  end

  test "a second run copies nothing and replaces nothing", %{dir: dir} do
    run_in(dir, @args)
    context = Path.join(dir, "lib/shop/departments.ex")
    File.write!(context, "# mine\n")
    before = Path.wildcard(Path.join(dir, "priv/repo/migrations/*")) |> Enum.sort()

    output = run_in(dir, @args)

    assert File.read!(context) == "# mine\n"
    assert output =~ "0 file(s) written."
    assert output =~ "0 migration(s) copied"
    assert Enum.sort(Path.wildcard(Path.join(dir, "priv/repo/migrations/*"))) == before
  end

  test "refuses an app without workspaces", %{dir: dir} do
    assert_raise Mix.Error, ~r/Departments belong to a workspace/, fn ->
      run_in(dir, @args ++ ["--tenancy", "none"])
    end

    refute File.exists?(Path.join(dir, "lib/shop/departments.ex"))
  end
end
