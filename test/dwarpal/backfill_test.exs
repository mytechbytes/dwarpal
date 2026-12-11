defmodule Dwarpal.BackfillTest do
  # Changes the global config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import ExUnit.CaptureIO

  alias Dwarpal.Workspaces
  alias Dwarpal.Workspaces.Workspace

  defp personal(user), do: TestRepo.get_by(Workspace, personal_user_id: user.id)

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    %{
      verified: for(_ <- 1..3, do: confirmed_user_fixture()),
      has_one: workspace_owner(),
      unverified: for(_ <- 1..2, do: user_fixture())
    }
  end

  defp workspace_owner do
    user = confirmed_user_fixture()
    {:ok, _} = Workspaces.ensure_personal_workspace(user)
    user
  end

  test "gives every verified user without one a personal workspace", ctx do
    assert %{created: 3, existing: 1, unconfirmed: 2, failed: 0} =
             Workspaces.backfill_personal_workspaces()

    for user <- ctx.verified ++ [ctx.has_one], do: assert(personal(user))
    for user <- ctx.unverified, do: refute(personal(user))
  end

  test "makes the owner of each, with the usual slug rules", %{verified: [user | _]} do
    Workspaces.backfill_personal_workspaces()

    {workspace, membership} = Workspaces.list_workspaces(user) |> hd()
    assert workspace.personal_user_id == user.id
    assert membership.roles == ["owner"]
  end

  test "can be run again, and then makes nothing" do
    assert %{created: 3} = Workspaces.backfill_personal_workspaces()
    assert %{created: 0, existing: 4, unconfirmed: 2} = Workspaces.backfill_personal_workspaces()
  end

  test "a dry run counts and makes nothing", ctx do
    assert %{created: 3, existing: 1} = Workspaces.backfill_personal_workspaces(dry_run: true)
    for user <- ctx.verified, do: refute(personal(user))
  end

  test "goes through every user whatever the batch size" do
    assert %{created: 3, existing: 1, unconfirmed: 2} =
             Workspaces.backfill_personal_workspaces(batch_size: 2)

    assert %{created: 0, existing: 4} = Workspaces.backfill_personal_workspaces(batch_size: 1)
  end

  test "tells the app about each workspace it makes" do
    put_config(callbacks: Dwarpal.TestCallbacks)
    Workspaces.backfill_personal_workspaces()

    for _ <- 1..3, do: assert_received({:workspace_created, %Workspace{}})
    refute_received {:workspace_created, _}
  end

  test "needs workspaces" do
    put_config(tenancy: :none)
    assert_raise Dwarpal.TenancyError, fn -> Workspaces.backfill_personal_workspaces() end
  end

  describe "mix dwarpal.tenancy.backfill" do
    alias Mix.Tasks.Dwarpal.Tenancy.Backfill

    test "says what it did" do
      capture_io(fn -> Backfill.run(["--dry-run"]) end)
      assert_received {:mix_shell, :info, [dry]}
      assert dry =~ "would be made: 3"

      Backfill.run([])
      assert_received {:mix_shell, :info, [done]}
      assert done =~ "made: 3"
      assert done =~ "Already had one:           1"
      assert done =~ "Email not verified:        2"
    end

    test "explains when the app has no workspaces" do
      put_config(tenancy: :none)
      assert_raise Mix.Error, ~r/tenancy is :none/, fn -> Backfill.run([]) end
    end
  end
end
