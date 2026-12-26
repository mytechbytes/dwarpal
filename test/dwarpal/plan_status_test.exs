defmodule Dwarpal.PlanStatusTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import Swoosh.TestAssertions

  alias Dwarpal.{Admin, Maintenance, Notifications, Plans, Scope}
  alias Dwarpal.Audit.Event

  setup :set_swoosh_global

  setup do
    owner = confirmed_user_fixture()
    %{owner: owner}
  end

  defp trial_workspace(owner, plans \\ [trial: {3, :month}]) do
    put_config(plans: plans)
    workspace_fixture(owner, %{slug: "trial-#{System.unique_integer([:positive])}"})
  end

  defp in_days(days),
    do: DateTime.utc_now(:second) |> DateTime.add(days * 86_400 - 60, :second)

  test "no trial is configured by default, and no row means active", %{owner: owner} do
    workspace = workspace_fixture(owner, %{slug: "plain-co"})

    assert Plans.status(workspace) == %{status: :active, ends_at: nil, days_left: nil}
    assert Plans.writable?(workspace)
  end

  test "a new workspace starts on the trial", %{owner: owner} do
    workspace = trial_workspace(owner)

    assert %{status: :trial, days_left: days} = Plans.status(workspace)
    assert days in 89..92
  end

  test "an ended trial is read-only", %{owner: owner} do
    workspace = trial_workspace(owner)
    Plans.start_trial(workspace, in_days(-1))

    assert %{status: :expired, days_left: 0} = Plans.status(workspace)
    refute Plans.writable?(workspace)
  end

  test "or falls back to the default limits", %{owner: owner} do
    workspace = trial_workspace(owner, on_expiry: :default_plan, default_seats: 2)
    Plans.put(workspace, plan: "pro", seats: 50)
    Plans.expire(workspace)

    assert Plans.writable?(workspace)
    assert %{name: "free", seats: 2} = Plans.get(workspace)
  end

  test "put/2 changes limits and leaves the status and dates", %{owner: owner} do
    workspace = trial_workspace(owner)
    before = Plans.status(workspace)

    Plans.put(workspace, plan: "pro", seats: 9)

    assert %{status: :trial, ends_at: ends_at} = Plans.status(workspace)
    assert ends_at == before.ends_at
    assert Plans.get(workspace).seats == 9
  end

  test "a paid period ends on its date", %{owner: owner} do
    workspace = trial_workspace(owner)

    Plans.activate(workspace, paid_until: in_days(10))
    assert %{status: :active, days_left: 10} = Plans.status(workspace)

    Plans.activate(workspace, paid_until: in_days(-1))
    assert Plans.status(workspace).status == :expired
  end

  test "operators extend, activate and expire, with an audit trail", %{owner: owner} do
    workspace = trial_workspace(owner)
    {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    scope = Scope.for_user(admin)
    Plans.start_trial(workspace, in_days(-5))

    assert Admin.change_plan(scope, workspace.id, {:extend_trial, 7}) == :ok
    assert %{status: :trial, days_left: 7} = Plans.status(workspace)
    assert Admin.change_plan(scope, workspace.id, :activate) == :ok
    assert %{status: :active, ends_at: nil} = Plans.status(workspace)
    assert Admin.change_plan(scope, workspace.id, :expire) == :ok
    assert Plans.status(workspace).status == :expired

    assert TestRepo.aggregate(from(e in Event, where: e.action == "plan.changed"), :count) == 3

    assert Admin.change_plan(Scope.for_user(owner), workspace.id, :activate) ==
             {:error, :forbidden}

    assert Admin.change_plan(scope, "junk", :activate) == {:error, :not_found}
  end

  test "the plug blocks writes only", %{owner: owner} do
    workspace = trial_workspace(owner)
    Plans.expire(workspace)
    scope = workspace_scope(owner, workspace)

    request = fn method ->
      method
      |> Plug.Test.conn("/")
      |> Plug.Conn.assign(:current_scope, scope)
      |> Plans.require_writable([])
    end

    refute request.(:get).halted
    assert %{halted: true, status: 403} = request.(:post)
  end

  test "owners are told once per reminder day", %{owner: owner} do
    workspace = trial_workspace(owner)
    Plans.start_trial(workspace, in_days(14))

    assert Maintenance.run().plan_notices == {:ok, 1}
    assert_receive {:email, %{subject: subject}}, 2_000
    assert subject =~ "ends in 14 days"
    assert Maintenance.run().plan_notices == {:ok, 0}

    Plans.start_trial(workspace, in_days(3))
    assert Maintenance.run().plan_notices == {:ok, 1}
    assert [%{kind: "plan_expiry"} | _] = Notifications.list(owner)
    refute Notifications.enabled?()
  end

  test "a bad trial length stops boot" do
    assert_raise ArgumentError, ~r/trial/, fn ->
      Dwarpal.Config.validate!(repo: MyApp.Repo, plans: [trial: {3, :week}])
    end
  end
end
