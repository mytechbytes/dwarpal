defmodule Dwarpal.ReportingLinesTest do
  # async: false, because it turns the departments config on, which is global.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Audit, Members}

  setup do
    put_config(departments: [enabled: true], roles: [owner: :all, member: []])

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner)
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp person(workspace) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user)
    user
  end

  defp user_ids(memberships), do: Enum.map(memberships, & &1.user.id)
  defp actions(scope), do: scope |> Audit.list() |> Enum.map(& &1.action)

  describe "set_manager/3 and clear_manager/2" do
    test "sets, replaces and clears the manager", %{workspace: workspace, scope: scope} do
      [ann, bob, cy] = for _ <- 1..3, do: person(workspace)

      assert {:ok, _} = Members.set_manager(scope, ann.id, bob.id)
      assert {:ok, %{user: %{id: id}}} = Members.manager(scope, ann.id)
      assert id == bob.id

      assert {:ok, _} = Members.set_manager(scope, ann.id, cy.id)
      assert {:ok, %{user: %{id: id}}} = Members.manager(scope, ann.id)
      assert id == cy.id

      assert {:ok, _} = Members.clear_manager(scope, ann.id)
      assert {:ok, nil} = Members.manager(scope, ann.id)
      assert "member.manager_set" in actions(scope)
      assert "member.manager_cleared" in actions(scope)
    end

    test "setting the same manager or clearing none logs nothing",
         %{workspace: workspace, scope: scope} do
      [ann, bob] = for _ <- 1..2, do: person(workspace)

      assert {:ok, _} = Members.clear_manager(scope, ann.id)
      {:ok, _} = Members.set_manager(scope, ann.id, bob.id)
      {:ok, _} = Members.set_manager(scope, ann.id, bob.id)

      assert Enum.count(actions(scope), &(&1 == "member.manager_set")) == 1
      refute "member.manager_cleared" in actions(scope)
    end

    test "nobody manages themselves", %{workspace: workspace, scope: scope} do
      ann = person(workspace)
      assert {:error, :self_manager} = Members.set_manager(scope, ann.id, ann.id)
    end

    test "a loop is refused, however long", %{workspace: workspace, scope: scope} do
      [a, b, c] = for _ <- 1..3, do: person(workspace)
      {:ok, _} = Members.set_manager(scope, b.id, a.id)
      {:ok, _} = Members.set_manager(scope, c.id, b.id)

      assert {:error, :cycle} = Members.set_manager(scope, a.id, b.id)
      assert {:error, :cycle} = Members.set_manager(scope, a.id, c.id)
    end

    test "both people must be in the workspace", %{workspace: workspace, scope: scope} do
      ann = person(workspace)
      stranger = confirmed_user_fixture()

      assert {:error, :not_a_member} = Members.set_manager(scope, ann.id, stranger.id)
      assert {:error, :not_found} = Members.set_manager(scope, stranger.id, ann.id)
      assert {:error, :not_found} = Members.set_manager(scope, "nonsense", ann.id)
      assert {:error, :not_found} = Members.clear_manager(scope, stranger.id)
    end

    test "needs departments:manage and the switch", %{workspace: workspace, scope: scope} do
      [ann, bob] = for _ <- 1..2, do: person(workspace)

      assert {:error, :forbidden} =
               Members.set_manager(workspace_scope(ann, workspace), ann.id, bob.id)

      assert {:error, :forbidden} = Members.clear_manager(workspace_scope(ann, workspace), ann.id)

      put_config(departments: [enabled: false])
      assert {:error, :disabled} = Members.set_manager(scope, ann.id, bob.id)
      assert {:error, :disabled} = Members.clear_manager(scope, ann.id)
    end

    test "a manager who leaves the workspace clears the link", %{
      workspace: workspace,
      scope: scope
    } do
      [ann, bob] = for _ <- 1..2, do: person(workspace)
      {:ok, _} = Members.set_manager(scope, ann.id, bob.id)

      {:ok, _} = Members.remove(scope, bob.id)
      assert {:ok, nil} = Members.manager(scope, ann.id)
      assert {:ok, _} = Members.get(scope, ann.id)
    end
  end

  describe "reading the reporting lines" do
    setup %{workspace: workspace, scope: scope} do
      [boss, lead, dev1, dev2, other] = for _ <- 1..5, do: person(workspace)
      {:ok, _} = Members.set_manager(scope, lead.id, boss.id)
      {:ok, _} = Members.set_manager(scope, dev1.id, lead.id)
      {:ok, _} = Members.set_manager(scope, dev2.id, lead.id)

      %{boss: boss, lead: lead, dev1: dev1, dev2: dev2, other: other}
    end

    test "direct_reports/2", %{scope: scope, boss: boss, lead: lead, dev1: dev1, dev2: dev2} do
      assert user_ids(Members.direct_reports(scope, boss.id)) == [lead.id]

      assert Enum.sort(user_ids(Members.direct_reports(scope, lead.id))) ==
               Enum.sort([dev1.id, dev2.id])

      assert Members.direct_reports(scope, dev1.id) == []
    end

    test "all_reports/2", %{scope: scope, boss: boss, lead: lead, dev1: dev1, dev2: dev2} do
      assert Enum.sort(user_ids(Members.all_reports(scope, boss.id))) ==
               Enum.sort([lead.id, dev1.id, dev2.id])
    end

    test "reporting_chain/2 goes upwards", %{
      scope: scope,
      boss: boss,
      lead: lead,
      dev1: dev1,
      other: other
    } do
      assert user_ids(Members.reporting_chain(scope, dev1.id)) == [lead.id, boss.id]
      assert Members.reporting_chain(scope, boss.id) == []
      assert Members.reporting_chain(scope, other.id) == []
    end

    test "unknown people have no lines", %{scope: scope} do
      assert Members.direct_reports(scope, Ecto.UUID.generate()) == []
      assert Members.all_reports(scope, "nonsense") == []
      assert Members.reporting_chain(scope, Ecto.UUID.generate()) == []
      assert {:error, :not_found} = Members.manager(scope, Ecto.UUID.generate())
      assert {:error, :not_found} = Members.manager(scope, "nonsense")
    end
  end
end
