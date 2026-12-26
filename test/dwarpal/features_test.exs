defmodule Dwarpal.FeaturesTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Features, Scope}
  alias Dwarpal.Audit.Event

  setup do
    put_config(
      features: [
        quotes: [name: "Quotes", default: true],
        labs: [name: "Labs"]
      ]
    )

    Features.reset()
    on_exit(&Features.reset/0)

    {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    owner = confirmed_user_fixture()

    %{
      admin: Scope.for_user(admin),
      owner: owner,
      workspace: workspace_fixture(owner, %{slug: "flag-co"}),
      other: workspace_fixture(owner, %{slug: "flag-other"})
    }
  end

  test "uses the config default until switched", %{workspace: workspace} do
    assert Features.enabled?(:quotes)
    refute Features.enabled?(:labs, workspace)
  end

  test "an undeclared flag raises", %{admin: admin} do
    assert_raise ArgumentError, fn -> Features.enabled?(:nope) end
    assert_raise ArgumentError, fn -> Features.put(admin, :nope, true) end
  end

  test "a workspace override wins over the default", ctx do
    :ok = Features.put(ctx.admin, :labs, true, workspace: ctx.workspace)

    assert Features.enabled?(:labs, ctx.workspace)
    assert [{%{slug: "flag-co"}, true}] = Features.overrides(:labs)
    assert Features.enabled?(:labs, workspace_scope(ctx.owner, ctx.workspace))
    refute Features.enabled?(:labs, ctx.other)
    refute Features.enabled?(:labs)
  end

  test "switched off globally is off everywhere", ctx do
    :ok = Features.put(ctx.admin, :quotes, true, workspace: ctx.workspace)
    :ok = Features.put(ctx.admin, :quotes, false)

    refute Features.enabled?(:quotes)
    refute Features.enabled?(:quotes, ctx.workspace)
  end

  test "switched on globally still lets a workspace be switched off", ctx do
    :ok = Features.put(ctx.admin, :labs, true)
    :ok = Features.put(ctx.admin, :labs, false, workspace: ctx.workspace)

    refute Features.enabled?(:labs, ctx.workspace)
    assert Features.enabled?(:labs, ctx.other)
  end

  test "nil goes back to the default, and each change is audited once", ctx do
    :ok = Features.put(ctx.admin, :labs, true)
    :ok = Features.put(ctx.admin, :labs, true)
    :ok = Features.put(ctx.admin, :labs, false)
    :ok = Features.put(ctx.admin, :labs, nil)
    :ok = Features.put(ctx.admin, :labs, nil)

    assert Features.state(:labs) == %{global: nil, workspaces: %{}}

    events =
      TestRepo.all(
        from e in Event, where: e.action == "feature.changed", order_by: [e.inserted_at, e.id]
      )

    assert length(events) == 3

    assert Enum.any?(
             events,
             &(&1.metadata == %{"feature" => "labs", "old" => true, "new" => false})
           )
  end

  test "needs the platform permission", %{workspace: workspace} do
    scope = Scope.for_user(confirmed_user_fixture())
    assert Features.put(scope, :labs, true) == {:error, :forbidden}
    refute Features.enabled?(:labs, workspace)
  end

  test "the plug answers 404 when off" do
    conn = Plug.Test.conn(:get, "/") |> Plug.Conn.assign(:current_scope, Scope.new())

    assert Features.require_feature(conn, :quotes) == conn

    assert_raise Dwarpal.Workspaces.NotFoundError, fn ->
      Features.require_feature(conn, :labs)
    end
  end

  test "the cache is cleared when another node says so", ctx do
    :ok = Features.put(ctx.admin, :labs, true)
    assert Features.enabled?(:labs)
    TestRepo.delete_all(Dwarpal.Features.Flag)
    assert Features.enabled?(:labs)

    send(Dwarpal.Features.Cache, {:dwarpal, :features_changed})
    :sys.get_state(Dwarpal.Features.Cache)
    refute Features.enabled?(:labs)
  end

  test "another workspace's override cannot be read under row-level security", ctx do
    :ok = Features.put(ctx.admin, :labs, true, workspace: ctx.other)

    assert_rls_hidden(ctx.workspace)
  end

  defp assert_rls_hidden(workspace) do
    put_config(rls: [enabled: true])

    {:ok, rows} =
      TestRepo.transaction(fn ->
        TestRepo.query!("SET LOCAL ROLE #{Dwarpal.Migration.app_role()}")

        {:ok, rows} =
          Dwarpal.Tenant.transaction(workspace.id, fn ->
            TestRepo.all(Dwarpal.Features.Flag)
          end)

        TestRepo.query!("RESET ROLE")
        rows
      end)

    assert rows == []
  end
end
