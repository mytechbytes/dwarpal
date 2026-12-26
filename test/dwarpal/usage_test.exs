defmodule Dwarpal.UsageTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Maintenance, Plans, Scope, Usage}

  setup do
    owner = confirmed_user_fixture()
    %{owner: owner, workspace: workspace_fixture(owner, %{slug: "use-co"})}
  end

  test "stops at the plan's quota", %{workspace: workspace, owner: owner} do
    Plans.put(workspace, quotas: %{"documents" => 2})
    scope = workspace_scope(owner, workspace)

    assert Usage.consume(scope, :documents) == {:ok, 1}
    assert Usage.consume(workspace, :documents) == {:ok, 2}
    assert Usage.consume(scope, :documents) == {:error, :limit_reached}
    assert Usage.remaining(workspace, :documents) == 0
    assert Usage.used(workspace, :documents) == 2
  end

  test "is unlimited with no quota", %{workspace: workspace} do
    assert Usage.consume(workspace, :documents, amount: 100) == {:ok, 100}
    assert Usage.remaining(workspace, :documents) == :unlimited
  end

  test "counts for a user and for any key, apart from each other", %{owner: owner} do
    assert Usage.consume(owner, :asks, limit: 1) == {:ok, 1}
    assert Usage.consume(Scope.for_user(owner), :asks, limit: 1) == {:error, :limit_reached}
    assert Usage.consume("10.0.0.1", :asks, limit: 1) == {:ok, 1}
    assert Usage.consume("10.0.0.2", :asks, limit: 1) == {:ok, 1}
  end

  test "never takes more than the limit at once" do
    assert Usage.consume("k", :x, amount: 3, limit: 2) == {:error, :limit_reached}
    assert Usage.consume("k", :x, amount: 2, limit: 2) == {:ok, 2}
    assert_raise ArgumentError, fn -> Usage.consume("k", :x, amount: 0) end
  end

  test "gives back, never below zero" do
    Usage.consume("k", :x, limit: 5)
    assert Usage.refund("k", :x) == :ok
    assert Usage.refund("k", :x) == :ok
    assert Usage.used("k", :x) == 0
    assert Usage.remaining("k", :x, limit: 5) == 5
  end

  test "two requests for the last unit give exactly one success" do
    results =
      1..10
      |> Task.async_stream(fn _ -> Usage.consume("race", :x, limit: 1) end)
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
  end

  test "a day and a month follow the configured time zone" do
    put_config(usage: [time_zone: "Asia/Kolkata", periods: [d: :day, m: :month]])
    Usage.consume("k", :d)
    Usage.consume("k", :m)

    %{rows: rows} =
      TestRepo.query!("SELECT period FROM dwarpal_usage_counters ORDER BY name")

    %{rows: [[today]]} =
      TestRepo.query!("SELECT to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM-DD')")

    assert rows == [[today], [String.slice(today, 0, 7)]]
  end

  test "maintenance removes old daily and monthly counters only" do
    put_config(usage: [periods: [d: :day, m: :month]])
    for name <- [:d, :m, :forever], do: Usage.consume("k", name)
    TestRepo.query!("UPDATE dwarpal_usage_counters SET updated_at = now() - interval '500 days'")

    assert Maintenance.run().usage == {:ok, 2}
    assert Usage.used("k", :forever) == 1
  end

  test "a bad zone or period stops boot" do
    for usage <- [[time_zone: "IST"], [periods: [x: :week]]] do
      assert_raise ArgumentError, ~r/usage/, fn ->
        Dwarpal.Config.validate!(repo: MyApp.Repo, usage: usage)
      end
    end
  end
end
