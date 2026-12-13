defmodule Dwarpal.PlansTest do
  # async: false — one test sets the global plans default via config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Plans

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Plans Co", slug: "plans-co"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  describe "get/1 and defaults (AP-03)" do
    test "a workspace with no plan row is unlimited by default", %{workspace: workspace} do
      assert Plans.get(workspace) == %{name: "free", seats: nil, apps: nil, quotas: %{}}
    end

    test "the configured default applies when there is no row", %{workspace: workspace} do
      put_config(plans: [default_name: "starter", default_seats: 3, default_apps: ["gst"]])
      assert Plans.get(workspace) == %{name: "starter", seats: 3, apps: ["gst"], quotas: %{}}
    end

    test "accepts a scope or a workspace id", %{workspace: workspace, scope: scope} do
      assert Plans.get(scope) == Plans.get(workspace)
      assert Plans.get(workspace.id) == Plans.get(workspace)
    end
  end

  describe "put/2 and clear/1 (AP-03)" do
    test "stores and reads back the plan", %{workspace: workspace} do
      assert {:ok, limits} =
               Plans.put(workspace,
                 plan: "pro",
                 seats: 25,
                 apps: ["gst", "quotes"],
                 quotas: %{"documents" => 1000}
               )

      assert limits == %{
               name: "pro",
               seats: 25,
               apps: ["gst", "quotes"],
               quotas: %{"documents" => 1000}
             }

      assert Plans.get(workspace) == limits
    end

    test "replaces the whole plan — a limit left out becomes unlimited", %{workspace: workspace} do
      {:ok, _} = Plans.put(workspace, plan: "pro", seats: 10, apps: ["gst"])
      {:ok, limits} = Plans.put(workspace, plan: "free")

      assert limits == %{name: "free", seats: nil, apps: nil, quotas: %{}}
    end

    test "clear reverts to the default", %{workspace: workspace} do
      {:ok, _} = Plans.put(workspace, plan: "pro", seats: 10)
      assert :ok = Plans.clear(workspace)
      assert Plans.get(workspace).seats == nil
    end
  end

  describe "quota/2 (AP-03)" do
    test "reads a host-defined counter, or nil when unset", %{workspace: workspace, scope: scope} do
      {:ok, _} = Plans.put(workspace, quotas: %{"documents" => 5})

      assert Plans.quota(scope, :documents) == 5
      assert Plans.quota(scope, "documents") == 5
      assert Plans.quota(scope, :storage_mb) == nil
    end
  end

  describe "seat_usage/1 (AP-03)" do
    test "counts members (and the limit) for display", %{workspace: workspace, scope: scope} do
      # The owner is the only member so far, and no plan means no limit.
      assert Plans.seat_usage(scope) == {1, nil}

      membership_fixture(workspace, confirmed_user_fixture(), ["member"])
      {:ok, _} = Plans.put(workspace, seats: 5)

      assert Plans.seat_usage(scope) == {2, 5}
      # Also by workspace (not scope), e.g. for a background job.
      assert Plans.seat_usage(workspace) == {2, 5}
    end
  end
end
