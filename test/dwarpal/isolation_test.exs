defmodule Dwarpal.IsolationTest do
  # Switches the database role and the global config, so it runs alone.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{MissingScopeError, Query, Scope, Tenant, TestInvoice, Workspaces}
  alias Dwarpal.Workspaces.{Membership, SlugRedirect, Workspace}

  setup do
    put_config(rls: [enabled: true])

    owner_a = confirmed_user_fixture()
    owner_b = confirmed_user_fixture()
    a = workspace_fixture(owner_a, %{slug: "iso-a"})
    b = workspace_fixture(owner_b, %{slug: "iso-b"})

    TestRepo.insert!(%TestInvoice{number: "A-1", workspace_id: a.id})
    TestRepo.insert!(%TestInvoice{number: "A-2", workspace_id: a.id})
    TestRepo.insert!(%TestInvoice{number: "B-1", workspace_id: b.id})

    %{a: a, b: b, owner_a: owner_a, owner_b: owner_b}
  end

  # The test connection is a superuser, which skips RLS. From here on the
  # transaction runs as the plain role the app would use.
  defp as_app_role, do: TestRepo.query!("SET LOCAL ROLE #{Dwarpal.Migration.app_role()}")

  defp numbers(rows), do: rows |> Enum.map(& &1.number) |> Enum.sort()

  describe "the database role" do
    test "the superuser sees every workspace's rows, which is why the app must not use it" do
      assert numbers(TestRepo.all(TestInvoice)) == ["A-1", "A-2", "B-1"]
    end

    test "the app role is not a superuser and does not bypass RLS" do
      %{rows: [[super?, bypass?]]} =
        TestRepo.query!(
          "SELECT rolsuper, rolbypassrls FROM pg_roles WHERE rolname = $1",
          [Dwarpal.Migration.app_role()]
        )

      refute super?
      refute bypass?
    end
  end

  describe "business tables under RLS (WS-12)" do
    test "with no workspace set, no rows are visible" do
      as_app_role()
      assert TestRepo.all(TestInvoice) == []
    end

    test "an unfiltered query sees only the current workspace's rows", %{a: a, b: b} do
      as_app_role()

      assert {:ok, ["A-1", "A-2"]} =
               Tenant.transaction(a.id, fn -> numbers(TestRepo.all(TestInvoice)) end)

      assert {:ok, ["B-1"]} =
               Tenant.transaction(b.id, fn -> numbers(TestRepo.all(TestInvoice)) end)
    end

    test "a row of another workspace cannot be fetched by id", %{a: a, b: b} do
      b_invoice = TestRepo.get_by!(TestInvoice, workspace_id: b.id)
      as_app_role()

      assert {:ok, nil} =
               Tenant.transaction(a.id, fn -> TestRepo.get(TestInvoice, b_invoice.id) end)

      assert {:ok, %TestInvoice{}} =
               Tenant.transaction(b.id, fn -> TestRepo.get(TestInvoice, b_invoice.id) end)
    end

    test "another workspace's rows cannot be updated or deleted", %{a: a} do
      as_app_role()

      assert {:ok, {0, nil}} =
               Tenant.transaction(a.id, fn ->
                 TestRepo.update_all(from(i in TestInvoice, where: i.number == "B-1"),
                   set: [number: "hacked"]
                 )
               end)

      assert {:ok, {0, nil}} =
               Tenant.transaction(a.id, fn ->
                 TestRepo.delete_all(from(i in TestInvoice, where: i.number == "B-1"))
               end)

      assert {:ok, {2, nil}} =
               Tenant.transaction(a.id, fn -> TestRepo.delete_all(TestInvoice) end)

      # The superuser sees that B's row is still there.
      TestRepo.query!("RESET ROLE")
      assert numbers(TestRepo.all(TestInvoice)) == ["B-1"]
    end

    test "a row cannot be written into another workspace", %{a: a, b: b} do
      as_app_role()

      assert_raise Postgrex.Error, ~r/row-level security/, fn ->
        Tenant.transaction(a.id, fn ->
          TestRepo.insert!(%TestInvoice{number: "sneaky", workspace_id: b.id})
        end)
      end
    end

    test "a row cannot be moved to another workspace", %{a: a, b: b} do
      as_app_role()

      assert_raise Postgrex.Error, ~r/row-level security/, fn ->
        Tenant.transaction(a.id, fn ->
          TestRepo.update_all(TestInvoice, set: [workspace_id: b.id])
        end)
      end
    end

    test "the setting does not outlive the transaction block", %{a: a} do
      as_app_role()
      assert {:ok, [_, _]} = Tenant.transaction(a.id, fn -> TestRepo.all(TestInvoice) end)
      assert TestRepo.all(TestInvoice) == []
    end

    test "nested blocks restore the outer workspace", %{a: a, b: b} do
      as_app_role()

      assert {:ok, {["B-1"], ["A-1", "A-2"]}} =
               Tenant.transaction(a.id, fn ->
                 {:ok, inner} =
                   Tenant.transaction(b.id, fn -> numbers(TestRepo.all(TestInvoice)) end)

                 {inner, numbers(TestRepo.all(TestInvoice))}
               end)
    end

    test "a fresh transaction on the same connection does not inherit the workspace", %{a: a} do
      as_app_role()
      assert {:ok, _} = Tenant.transaction(a.id, fn -> :ok end)

      %{rows: [[value]]} = TestRepo.query!("SELECT current_setting('app.workspace_id', true)")
      assert value in [nil, ""]
    end
  end

  describe "Dwarpal's own tables under RLS" do
    test "workspaces, memberships and slug redirects are hidden without a context" do
      as_app_role()

      assert TestRepo.all(Workspace) == []
      assert TestRepo.all(Membership) == []
      assert TestRepo.all(SlugRedirect) == []
    end

    test "a workspace context shows only its own workspace and members", %{a: a, owner_a: owner_a} do
      as_app_role()

      assert {:ok, {[workspace], [membership]}} =
               Tenant.transaction(a.id, fn ->
                 {TestRepo.all(Workspace), TestRepo.all(Membership)}
               end)

      assert workspace.id == a.id
      assert membership.user_id == owner_a.id
    end

    test "Dwarpal still resolves a user's workspaces, with the system flag put back", %{
      a: a,
      owner_a: owner_a
    } do
      as_app_role()

      assert {:ok, scope} = Workspaces.load_scope(owner_a, "iso-a")
      assert scope.workspace.id == a.id
      assert [{%{id: id}, _}] = Workspaces.list_workspaces(owner_a)
      assert id == a.id
      assert Workspaces.get_workspace_by_slug("iso-a")
      assert Workspaces.slug_in_use?("iso-b")

      # The system context ended with each call; plain queries see nothing again.
      assert TestRepo.all(Workspace) == []
    end

    test "a user cannot load a workspace they do not belong to", %{owner_a: owner_a} do
      as_app_role()
      assert :error = Workspaces.load_scope(owner_a, "iso-b")
    end

    test "creating, changing and renaming a workspace works as the app role" do
      user = confirmed_user_fixture()
      as_app_role()

      assert {:ok, workspace} =
               Workspaces.create_workspace(user, %{name: "Made", slug: "made-co"})

      scope = workspace_scope(user, workspace)
      assert {:ok, _} = Workspaces.update_workspace(scope, %{slug: "made-new"})
      assert {:redirect, "made-new"} = Workspaces.load_scope(user, "made-co")
      assert Workspaces.landing_path(Workspaces.touch_last_used(user, workspace)) == "/w/made-new"
    end

    test "a personal workspace is created as the app role" do
      put_config(workspace: [personal_workspace: true])
      user = confirmed_user_fixture()
      as_app_role()

      assert {:ok, workspace} = Workspaces.ensure_personal_workspace(user)
      assert {:ok, same} = Workspaces.ensure_personal_workspace(user)
      assert workspace.id == same.id
    end

    test "the system context is not open to business tables" do
      as_app_role()

      assert {:ok, []} =
               Tenant.transaction(Ecto.UUID.generate(), fn -> TestRepo.all(TestInvoice) end)

      assert Tenant.system(fn -> TestRepo.all(TestInvoice) end) == []
    end
  end

  describe "Dwarpal.Tenant" do
    test "transaction/2 takes a scope", %{a: a, owner_a: owner_a} do
      scope = workspace_scope(owner_a, a)
      assert {:ok, :done} = Tenant.transaction(scope, fn -> :done end)
    end

    test "transaction/2 returns Repo.rollback reasons", %{a: a} do
      assert {:error, :nope} = Tenant.transaction(a.id, fn -> TestRepo.rollback(:nope) end)
    end

    test "transaction/2 raises when the scope has no workspace" do
      assert_raise MissingScopeError, fn -> Tenant.transaction(Scope.new(), fn -> :ok end) end
    end

    test "system/1 returns what the function returns" do
      assert Tenant.system(fn -> :result end) == :result
    end

    test "nothing is sent to the database when RLS is off", %{a: a} do
      put_config(rls: [enabled: false])
      refute Tenant.enabled?()

      # Postgres reports a setting no one has set as NULL, or as "" on a
      # connection that has used it before. Either way it is not this workspace.
      assert {:ok, value} =
               Tenant.transaction(a.id, fn ->
                 %{rows: [[value]]} =
                   TestRepo.query!("SELECT current_setting('app.workspace_id', true)")

                 value
               end)

      assert value in [nil, ""]

      assert Tenant.system(fn -> :ok end) == :ok
    end
  end

  describe "Dwarpal.Query (WS-11)" do
    test "scoped/2 filters by the scope's workspace", %{
      a: a,
      b: b,
      owner_a: owner_a,
      owner_b: owner_b
    } do
      assert numbers(TestInvoice |> Query.scoped(workspace_scope(owner_a, a)) |> TestRepo.all()) ==
               ["A-1", "A-2"]

      assert numbers(TestInvoice |> Query.scoped(workspace_scope(owner_b, b)) |> TestRepo.all()) ==
               ["B-1"]
    end

    test "scoped/2 works on queries that already have clauses", %{a: a, owner_a: owner_a} do
      scope = workspace_scope(owner_a, a)

      query = from(i in TestInvoice, where: i.number == "A-1")
      assert [%{number: "A-1"}] = query |> Query.scoped(scope) |> TestRepo.all()

      query = from(i in TestInvoice, where: i.number == "B-1")
      assert [] = query |> Query.scoped(scope) |> TestRepo.all()
    end

    test "a scope without a workspace raises" do
      for scope <- [Scope.new(), Scope.for_user(confirmed_user_fixture())] do
        assert_raise MissingScopeError, fn -> Query.scoped(TestInvoice, scope) end
        assert_raise MissingScopeError, fn -> Query.workspace_id!(scope) end
        assert_raise MissingScopeError, fn -> Query.put_workspace(%{}, scope) end
      end

      assert_raise MissingScopeError, fn -> Query.scoped(TestInvoice, nil) end

      assert_raise MissingScopeError, ~r/needs a scope with a workspace/, fn ->
        Query.scoped(TestInvoice, %{})
      end
    end

    test "put_workspace/2 sets the workspace on structs, changesets and maps", %{
      a: a,
      owner_a: owner_a
    } do
      scope = workspace_scope(owner_a, a)

      assert %TestInvoice{workspace_id: id} = Query.put_workspace(%TestInvoice{}, scope)
      assert id == a.id

      changeset = Query.put_workspace(Ecto.Changeset.change(%TestInvoice{}), scope)
      assert changeset.changes.workspace_id == a.id

      assert Query.put_workspace(%{number: "1"}, scope) == %{number: "1", workspace_id: a.id}

      assert Query.put_workspace(%{"number" => "1"}, scope) == %{
               "number" => "1",
               "workspace_id" => a.id
             }
    end

    test "put_workspace/2 replaces a workspace id a form tried to set", %{
      a: a,
      b: b,
      owner_a: owner_a
    } do
      scope = workspace_scope(owner_a, a)

      assert Query.put_workspace(%{"workspace_id" => b.id}, scope)["workspace_id"] == a.id
      assert Query.put_workspace(%{workspace_id: b.id}, scope).workspace_id == a.id
      assert Query.put_workspace(%TestInvoice{workspace_id: b.id}, scope).workspace_id == a.id
    end
  end

  describe "composite unique indexes (WS-14)" do
    test "the same number can be used in two workspaces", %{a: a, b: b} do
      TestRepo.insert!(%TestInvoice{number: "SHARED-1", workspace_id: a.id})

      assert %TestInvoice{} =
               TestRepo.insert!(%TestInvoice{number: "SHARED-1", workspace_id: b.id})
    end

    test "but not twice in one workspace", %{a: a} do
      assert_raise Ecto.ConstraintError, ~r/test_invoices_workspace_id_number_index/, fn ->
        TestRepo.insert!(%TestInvoice{number: "A-1", workspace_id: a.id})
      end
    end
  end

  describe "background jobs (WS-13)" do
    test "new_job/4 stores the workspace id with string-keyed args", %{a: a, owner_a: owner_a} do
      for target <- [a.id, workspace_scope(owner_a, a)] do
        changeset =
          Dwarpal.Worker.new_job(Dwarpal.TestWorker, target, %{action: "count"}, queue: :other)

        assert changeset.changes.args == %{"action" => "count", "workspace_id" => a.id}
        assert changeset.changes.queue == "other"
      end
    end

    test "new_job/4 raises for a scope with no workspace" do
      assert_raise MissingScopeError, fn ->
        Dwarpal.Worker.new_job(Dwarpal.TestWorker, Scope.new(), %{})
      end
    end

    test "a job sees only its own workspace, even when it queries without a filter", %{a: a, b: b} do
      as_app_role()

      for {workspace, expected} <- [{a, ["A-1", "A-2"]}, {b, ["B-1"]}] do
        job = job(workspace.id, %{"action" => "count"})
        assert :ok = Dwarpal.TestWorker.perform(job)

        assert_received {:ran, scope, args, _job}
        assert scope.workspace.id == workspace.id
        refute Scope.signed_in?(scope)
        assert args == %{"action" => "count"}

        assert_received {:visible_invoices, numbers}
        assert Enum.sort(numbers) == expected
      end
    end

    test "a job writes into its own workspace", %{a: a} do
      as_app_role()
      assert :ok = Dwarpal.TestWorker.perform(job(a.id, %{"action" => "insert"}))

      assert {:ok, numbers} =
               Tenant.transaction(a.id, fn -> numbers(TestRepo.all(TestInvoice)) end)

      assert "from-job" in numbers
    end

    test "a failed job leaves nothing half-written", %{a: a} do
      as_app_role()
      assert {:error, :boom} = Dwarpal.TestWorker.perform(job(a.id, %{"action" => "fail"}))

      assert {:ok, numbers} =
               Tenant.transaction(a.id, fn -> numbers(TestRepo.all(TestInvoice)) end)

      refute "half-written" in numbers
    end

    test "a job with no workspace id, or an unknown one, is cancelled" do
      assert {:cancel, "job has no workspace_id"} =
               Dwarpal.TestWorker.perform(%Oban.Job{args: %{"action" => "count"}})

      assert {:cancel, "workspace not found"} =
               Dwarpal.TestWorker.perform(job(Ecto.UUID.generate(), %{"action" => "count"}))
    end

    defp job(workspace_id, args),
      do: %Oban.Job{args: Map.put(args, "workspace_id", workspace_id)}
  end

  describe "Dwarpal.Migration" do
    test "app_role/0 is the configured role" do
      assert Dwarpal.Migration.app_role() == "app_user"
    end

    test "names that are not plain SQL names are refused" do
      for bad <- ["x; DROP TABLE users", "Robert'--", "a b", ""] do
        assert_raise ArgumentError, ~r/not a plain SQL name/, fn ->
          Dwarpal.Migration.enable_rls(bad)
        end

        assert_raise ArgumentError, fn -> Dwarpal.Migration.disable_rls(bad) end
        assert_raise ArgumentError, fn -> Dwarpal.Migration.create_app_role(bad) end
        assert_raise ArgumentError, fn -> Dwarpal.Migration.grant_app_role(bad) end
      end

      assert_raise ArgumentError, fn ->
        Dwarpal.Migration.enable_rls(:invoices, column: "id; --")
      end
    end
  end
end
