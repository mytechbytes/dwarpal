defmodule Dwarpal.TenancyConfigTest do
  # Changes the global config and application environment.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import ExUnit.CaptureIO

  alias Dwarpal.{Config, Migrations, Tenancy, Tenant, UI, Workspaces}
  alias Dwarpal.Workspaces.Workspace

  @minimal [repo: MyApp.Repo]

  defp invalid(opts) do
    assert {:error, %NimbleOptions.ValidationError{} = error} = Config.validate(opts)
    error
  end

  describe "the option" do
    test "defaults to workspaces, which is what 0.1 did" do
      assert {:ok, config} = Config.validate(@minimal)
      assert config[:tenancy] == :workspaces
    end

    test "accepts each mode" do
      for mode <- Tenancy.modes() do
        assert {:ok, config} = Config.validate(@minimal ++ [tenancy: mode])
        assert config[:tenancy] == mode
      end
    end

    test "names the key when the mode is unknown" do
      error = invalid(@minimal ++ [tenancy: :teams])
      assert error.key == :tenancy
      assert Exception.message(error) =~ ":tenancy"
    end
  end

  describe "settings that need workspaces, with tenancy none" do
    test "personal_workspace on is refused" do
      error = invalid(@minimal ++ [tenancy: :none, workspace: [personal_workspace: true]])
      assert error.keys_path == [:workspace, :personal_workspace]
      assert error.message =~ "tenancy is :none"
    end

    test "apps are refused" do
      error = invalid(@minimal ++ [tenancy: :none, apps: [gst: [name: "GST"]]])
      assert error.keys_path == [:apps]
      assert error.message =~ "per workspace"
    end

    test "an rls setting that was written down is refused" do
      error = invalid(@minimal ++ [tenancy: :none, rls: [enabled: true]])
      assert error.keys_path == [:rls, :enabled]
    end

    test "the rls default is not a conflict, and rls is off" do
      assert {:ok, config} = Config.validate(@minimal ++ [tenancy: :none])
      assert config[:rls][:enabled] == true

      put_config(tenancy: :none, rls: [enabled: false])
      refute Tenant.enabled?()
    end

    test "a quiet config is fine" do
      assert {:ok, _} = Config.validate(@minimal ++ [tenancy: :none, rls: [enabled: false]])

      assert {:ok, _} =
               Config.validate(
                 @minimal ++ [tenancy: :none, workspace: [personal_workspace: false]]
               )
    end
  end

  describe "tenancy personal" do
    test "switching personal_workspace off is refused" do
      error = invalid(@minimal ++ [tenancy: :personal, workspace: [personal_workspace: false]])
      assert error.keys_path == [:workspace, :personal_workspace]
    end

    test "leaving it out, or on, is fine" do
      assert {:ok, _} = Config.validate(@minimal ++ [tenancy: :personal])

      assert {:ok, _} =
               Config.validate(
                 @minimal ++ [tenancy: :personal, workspace: [personal_workspace: true]]
               )
    end
  end

  describe "personal_workspace?/0" do
    test "follows the mode, and the option only with workspaces" do
      put_config(tenancy: :workspaces, workspace: [personal_workspace: false])
      refute Tenancy.personal_workspace?()

      put_config(tenancy: :workspaces, workspace: [personal_workspace: true])
      assert Tenancy.personal_workspace?()

      put_config(tenancy: :none, workspace: [personal_workspace: false])
      refute Tenancy.personal_workspace?()
    end

    test "is on for personal, without the option" do
      original = Config.get()
      on_exit(fn -> Config.load!(original) end)

      Config.load!(repo: Dwarpal.TestRepo, tenancy: :personal, rls: [enabled: false])
      assert Tenancy.current() == :personal
      assert Tenancy.personal_workspace?()

      user = confirmed_user_fixture()
      assert :ok = Workspaces.after_user_verified(user)
      assert %Workspace{} = TestRepo.get_by(Workspace, personal_user_id: user.id)
    end
  end

  describe "with tenancy none" do
    setup do
      put_config(tenancy: :none)
      %{user: confirmed_user_fixture()}
    end

    test "workspace functions say why they cannot work", %{user: user} do
      for fun <- [
            fn -> Workspaces.create_workspace(user, %{name: "Acme"}) end,
            fn -> Workspaces.ensure_personal_workspace(user) end,
            fn -> Workspaces.list_workspaces(user) end,
            fn -> Workspaces.load_scope(user, "acme") end,
            fn -> Workspaces.get_workspace_by_slug("acme") end,
            fn -> Workspaces.slug_in_use?("acme") end
          ] do
        assert_raise Dwarpal.TenancyError, ~r/tenancy is :none/, fun
      end
    end

    test "verifying an email just works", %{user: user} do
      assert :ok = Workspaces.after_user_verified(user)
    end
  end

  describe "the generators follow the config" do
    setup do
      Mix.shell(Mix.Shell.Process)
      on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
      previous = Application.fetch_env(:dwarpal, :tenancy)

      on_exit(fn ->
        case previous do
          {:ok, value} -> Application.put_env(:dwarpal, :tenancy, value)
          :error -> Application.delete_env(:dwarpal, :tenancy)
        end
      end)

      :ok
    end

    test "configured/0 reads the application environment" do
      Application.delete_env(:dwarpal, :tenancy)
      assert Tenancy.configured() == :workspaces

      Application.put_env(:dwarpal, :tenancy, :none)
      assert Tenancy.configured() == :none

      Application.put_env(:dwarpal, :tenancy, "personal")
      assert Tenancy.configured() == :personal
    end

    @tag :tmp_dir
    test "gen.migrations copies what the config says, and --tenancy wins", %{tmp_dir: dir} do
      Application.put_env(:dwarpal, :tenancy, :none)
      Mix.Tasks.Dwarpal.Gen.Migrations.run(["--migrations-path", dir])
      assert length(File.ls!(dir)) == length(Migrations.files(:none))

      other = Path.join(dir, "all")

      Mix.Tasks.Dwarpal.Gen.Migrations.run([
        "--migrations-path",
        other,
        "--tenancy",
        "workspaces"
      ])

      assert length(File.ls!(other)) == length(Migrations.files(:workspaces))
    end

    test "the installer uses the mode in config when none is given, and --tenancy changes it" do
      import Igniter.Test

      project = phx_test_project()
      install = &Igniter.compose_task(project, "dwarpal.install", &1)

      files =
        &Enum.count(Rewrite.sources(&1.rewrite), fn s -> s.path =~ "priv/repo/migrations/" end)

      Application.put_env(:dwarpal, :tenancy, :none)
      from_config = install.(["--no-ui"])
      assert files.(from_config) == length(Migrations.files(:none))
      assert diff(from_config, only: "config/config.exs") =~ "tenancy: :none"

      asked = install.(["--no-ui", "--tenancy", "workspaces"])
      assert files.(asked) == length(Migrations.files(:workspaces))
      assert diff(asked, only: "config/config.exs") =~ "tenancy: :workspaces"
    end

    test "the installer will not take workspaces away" do
      import Igniter.Test

      project = phx_test_project()

      Application.put_env(:dwarpal, :tenancy, :workspaces)
      igniter = Igniter.compose_task(project, "dwarpal.install", ["--tenancy", "none"])
      assert [issue | _] = igniter.issues
      assert issue =~ "only adds workspaces"

      # A first install, with nothing configured yet, is fine.
      Application.delete_env(:dwarpal, :tenancy)
      igniter = Igniter.compose_task(project, "dwarpal.install", ["--tenancy", "none"])
      assert igniter.issues == []
    end

    @tag :tmp_dir
    test "gen.ui leaves out the workspace screens when the config says none", %{tmp_dir: dir} do
      Application.put_env(:dwarpal, :tenancy, :none)

      capture_io(fn ->
        File.cd!(dir, fn ->
          Mix.Tasks.Dwarpal.Gen.Ui.run(["--app", "Shop", "--web", "ShopWeb"])
        end)
      end)

      assert File.exists?(Path.join(dir, "lib/shop_web/live/user_live/login.ex"))
      refute File.exists?(Path.join(dir, "lib/shop_web/live/workspace_live"))
      assert length(UI.entries(UI.groups(), :none)) < length(UI.entries())
    end
  end
end
