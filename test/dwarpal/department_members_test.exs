defmodule Dwarpal.DepartmentMembersTest do
  # async: false, because it turns the departments config on, which is global.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Audit, Departments}
  alias Dwarpal.Departments.{Members, Roles}

  setup do
    put_config(
      departments: [enabled: true],
      roles: [owner: :all, member: []]
    )

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner)
    scope = workspace_scope(owner, workspace)
    {:ok, eng} = Departments.create(scope, %{name: "Engineering"})
    {:ok, support} = Departments.create(scope, %{name: "Support"})
    {:ok, qa} = Roles.create(scope, eng.id, %{name: "QA", max_members: 2})
    {:ok, pm} = Roles.create(scope, eng.id, %{name: "Project Manager", max_members: 1})
    {:ok, agent} = Roles.create(scope, support.id, %{name: "Agent"})

    %{
      owner: owner,
      workspace: workspace,
      scope: scope,
      eng: eng,
      support: support,
      qa: qa,
      pm: pm,
      agent: agent
    }
  end

  defp person(workspace) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user)
    user
  end

  defp actions(scope), do: scope |> Audit.list() |> Enum.map(& &1.action)

  describe "add/5" do
    test "adds a person, and the first department becomes primary",
         %{workspace: workspace, scope: scope, eng: eng, qa: qa} do
      user = person(workspace)

      assert {:ok, member} = Members.add(scope, eng.id, user.id, qa.id)
      assert member.is_primary
      assert member.department_role_id == qa.id
      assert "department_member.added" in actions(scope)
    end

    test "a later department is not primary unless asked",
         %{workspace: workspace, scope: scope, eng: eng, support: support, qa: qa, agent: agent} do
      user = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, user.id, qa.id)

      assert {:ok, %{is_primary: false}} = Members.add(scope, support.id, user.id, agent.id)

      assert [%{department: %{name: "Engineering"}, is_primary: true}, %{is_primary: false}] =
               Members.for_user(scope, user.id)
    end

    test "primary: true moves the primary flag", %{
      workspace: workspace,
      scope: scope,
      eng: eng,
      support: support,
      qa: qa,
      agent: agent
    } do
      user = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, user.id, qa.id)
      {:ok, _} = Members.add(scope, support.id, user.id, agent.id, primary: true)

      assert [%{department: %{name: "Support"}, is_primary: true}, %{is_primary: false}] =
               Members.for_user(scope, user.id)
    end

    test "a full role is refused, an unlimited one is not", %{
      workspace: workspace,
      scope: scope,
      eng: eng,
      pm: pm,
      support: support,
      agent: agent
    } do
      {:ok, _} = Members.add(scope, eng.id, person(workspace).id, pm.id)
      assert {:error, :role_full} = Members.add(scope, eng.id, person(workspace).id, pm.id)

      for _ <- 1..4, do: {:ok, _} = Members.add(scope, support.id, person(workspace).id, agent.id)
    end

    test "someone who is not in the workspace is refused", %{scope: scope, eng: eng, qa: qa} do
      stranger = confirmed_user_fixture()

      assert {:error, :not_a_member} = Members.add(scope, eng.id, stranger.id, qa.id)
      assert {:error, :not_a_member} = Members.add(scope, eng.id, Ecto.UUID.generate(), qa.id)
      assert {:error, :not_a_member} = Members.add(scope, eng.id, "nonsense", qa.id)
    end

    test "twice in one department is refused", %{
      workspace: workspace,
      scope: scope,
      eng: eng,
      qa: qa,
      pm: pm
    } do
      user = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, user.id, qa.id)

      assert {:error, :already_member} = Members.add(scope, eng.id, user.id, pm.id)
    end

    test "a role from another department is refused",
         %{workspace: workspace, scope: scope, eng: eng, agent: agent} do
      assert {:error, :role_mismatch} = Members.add(scope, eng.id, person(workspace).id, agent.id)
    end

    test "an archived department or role is refused",
         %{workspace: workspace, scope: scope, eng: eng, qa: qa, pm: pm} do
      {:ok, _} = Roles.archive(scope, qa.id)
      assert {:error, :archived} = Members.add(scope, eng.id, person(workspace).id, qa.id)

      {:ok, _} = Departments.archive(scope, eng.id)
      assert {:error, :archived} = Members.add(scope, eng.id, person(workspace).id, pm.id)
    end

    test "unknown department or role is not found", %{
      workspace: workspace,
      scope: scope,
      eng: eng,
      qa: qa
    } do
      user = person(workspace)
      assert {:error, :not_found} = Members.add(scope, Ecto.UUID.generate(), user.id, qa.id)
      assert {:error, :not_found} = Members.add(scope, eng.id, user.id, Ecto.UUID.generate())
    end

    test "needs departments:manage and the switch",
         %{workspace: workspace, scope: scope, eng: eng, qa: qa} do
      user = person(workspace)

      assert {:error, :forbidden} =
               Members.add(workspace_scope(user, workspace), eng.id, user.id, qa.id)

      put_config(departments: [enabled: false])
      assert {:error, :disabled} = Members.add(scope, eng.id, user.id, qa.id)
    end
  end

  describe "change_role/4" do
    test "moves a person to another role, checking the cap",
         %{workspace: workspace, scope: scope, eng: eng, qa: qa, pm: pm} do
      one = person(workspace)
      two = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, one.id, pm.id)
      {:ok, _} = Members.add(scope, eng.id, two.id, qa.id)

      assert {:error, :role_full} = Members.change_role(scope, eng.id, two.id, pm.id)
      assert {:ok, %{department_role_id: id}} = Members.change_role(scope, eng.id, one.id, qa.id)
      assert id == qa.id
      assert {:ok, _} = Members.change_role(scope, eng.id, two.id, pm.id)
      assert "department_member.role_changed" in actions(scope)
    end

    test "the same role changes nothing and logs nothing",
         %{workspace: workspace, scope: scope, eng: eng, qa: qa} do
      user = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, user.id, qa.id)

      assert {:ok, _} = Members.change_role(scope, eng.id, user.id, qa.id)
      refute "department_member.role_changed" in actions(scope)
    end

    test "refuses a role of another department, an archived role and a non-member",
         %{workspace: workspace, scope: scope, eng: eng, qa: qa, pm: pm, agent: agent} do
      user = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, user.id, qa.id)

      assert {:error, :role_mismatch} = Members.change_role(scope, eng.id, user.id, agent.id)

      assert {:error, :not_found} =
               Members.change_role(scope, eng.id, person(workspace).id, pm.id)

      {:ok, _} = Roles.archive(scope, pm.id)
      assert {:error, :archived} = Members.change_role(scope, eng.id, user.id, pm.id)
    end
  end

  describe "set_primary/3" do
    test "moves the primary flag and logs it",
         %{workspace: workspace, scope: scope, eng: eng, support: support, qa: qa, agent: agent} do
      user = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, user.id, qa.id)
      {:ok, _} = Members.add(scope, support.id, user.id, agent.id)

      assert {:ok, %{is_primary: true}} = Members.set_primary(scope, support.id, user.id)

      assert [%{department: %{name: "Support"}}, %{is_primary: false}] =
               Members.for_user(scope, user.id)

      assert "department_member.primary_changed" in actions(scope)
    end

    test "the department that is already primary changes nothing",
         %{workspace: workspace, scope: scope, eng: eng, qa: qa} do
      user = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, user.id, qa.id)

      assert {:ok, %{is_primary: true}} = Members.set_primary(scope, eng.id, user.id)
      refute "department_member.primary_changed" in actions(scope)
    end

    test "a department they are not in is not found", %{
      workspace: workspace,
      scope: scope,
      eng: eng
    } do
      assert {:error, :not_found} = Members.set_primary(scope, eng.id, person(workspace).id)
    end
  end

  describe "remove/3" do
    test "removes a person, and removing the primary leaves none until set",
         %{workspace: workspace, scope: scope, eng: eng, support: support, qa: qa, agent: agent} do
      user = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, user.id, qa.id)
      {:ok, _} = Members.add(scope, support.id, user.id, agent.id)

      assert {:ok, %{is_primary: true}} = Members.remove(scope, eng.id, user.id)

      assert [%{is_primary: false, department: %{name: "Support"}}] =
               Members.for_user(scope, user.id)

      assert "department_member.removed" in actions(scope)

      # With none primary, the next department they join becomes primary.
      {:ok, _} = Members.add(scope, eng.id, user.id, qa.id)

      assert [%{is_primary: true, department: %{name: "Engineering"}}, _] =
               Members.for_user(scope, user.id)
    end

    test "frees the place in a capped role",
         %{workspace: workspace, scope: scope, eng: eng, pm: pm} do
      one = person(workspace)
      two = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, one.id, pm.id)
      assert {:error, :role_full} = Members.add(scope, eng.id, two.id, pm.id)

      {:ok, _} = Members.remove(scope, eng.id, one.id)
      assert {:ok, _} = Members.add(scope, eng.id, two.id, pm.id)
    end

    test "someone who is not in it is not found", %{workspace: workspace, scope: scope, eng: eng} do
      assert {:error, :not_found} = Members.remove(scope, eng.id, person(workspace).id)
      assert {:error, :not_found} = Members.remove(scope, "nonsense", "nonsense")
    end
  end

  describe "reading" do
    test "list/3 and counts/1, with and without sub-departments",
         %{workspace: workspace, scope: scope, eng: eng, qa: qa} do
      {:ok, platform} = Departments.create(scope, %{name: "Platform", parent_id: eng.id})
      {:ok, dev} = Roles.create(scope, platform.id, %{name: "Dev"})
      a = person(workspace)
      b = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, a.id, qa.id)
      {:ok, _} = Members.add(scope, platform.id, b.id, dev.id)

      assert [%{membership: %{user: %{id: id}}, role: %{name: "QA"}}] =
               Members.list(scope, eng.id)

      assert id == a.id
      assert length(Members.list(scope, eng.id, include_descendants: true)) == 2
      assert Members.counts(scope) == %{eng.id => 1, platform.id => 1}
      assert Members.list(scope, "nonsense") == []
      assert Members.for_user(scope, "nonsense") == []
    end

    test "primaries/1 gives everyone's primary department",
         %{workspace: workspace, scope: scope, eng: eng, support: support, qa: qa, agent: agent} do
      one = person(workspace)
      two = person(workspace)
      none = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, one.id, qa.id)
      {:ok, _} = Members.add(scope, support.id, one.id, agent.id)
      {:ok, _} = Members.add(scope, support.id, two.id, agent.id)

      primaries = Members.primaries(scope)

      assert %{department: %{name: "Engineering"}, role: %{name: "QA"}} = primaries[one.id]
      assert %{department: %{name: "Support"}} = primaries[two.id]
      refute Map.has_key?(primaries, none.id)
    end

    test "department_ids/1 lists each person's departments",
         %{workspace: workspace, scope: scope, eng: eng, support: support, qa: qa, agent: agent} do
      one = person(workspace)
      none = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, one.id, qa.id)
      {:ok, _} = Members.add(scope, support.id, one.id, agent.id)

      ids = Members.department_ids(scope)

      assert Enum.sort(ids[one.id]) == Enum.sort([eng.id, support.id])
      refute Map.has_key?(ids, none.id)
    end

    test "removing a person from the workspace removes them from departments",
         %{workspace: workspace, scope: scope, eng: eng, qa: qa} do
      user = person(workspace)
      {:ok, _} = Members.add(scope, eng.id, user.id, qa.id)

      {:ok, _} = Dwarpal.Members.remove(scope, user.id)
      assert Members.list(scope, eng.id) == []
    end
  end
end
