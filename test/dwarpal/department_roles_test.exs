defmodule Dwarpal.DepartmentRolesTest do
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
    {:ok, dept} = Departments.create(scope, %{name: "Engineering"})

    %{owner: owner, workspace: workspace, scope: scope, dept: dept}
  end

  defp role!(scope, dept, name, max \\ nil) do
    {:ok, role} = Roles.create(scope, dept.id, %{name: name, max_members: max})
    role
  end

  defp actions(scope), do: scope |> Audit.list() |> Enum.map(& &1.action)

  describe "create/3" do
    test "creates a role with and without a limit", %{scope: scope, dept: dept} do
      assert {:ok, %{name: "QA", max_members: 10}} =
               Roles.create(scope, dept.id, %{name: "QA", max_members: 10})

      assert {:ok, %{name: "Dev", max_members: nil}} =
               Roles.create(scope, dept.id, %{"name" => "Dev"})

      assert "department_role.created" in actions(scope)
    end

    test "needs a name and a positive limit", %{scope: scope, dept: dept} do
      assert {:error, changeset} = Roles.create(scope, dept.id, %{})
      assert %{name: ["can't be blank"]} = errors_on(changeset)

      assert {:error, changeset} = Roles.create(scope, dept.id, %{name: "QA", max_members: 0})
      assert %{max_members: [_]} = errors_on(changeset)
    end

    test "a name is unique in a department, ignoring case, but not across departments",
         %{scope: scope, dept: dept} do
      role!(scope, dept, "QA")
      {:ok, other} = Departments.create(scope, %{name: "Support"})

      assert {:error, changeset} = Roles.create(scope, dept.id, %{name: "qa"})
      assert %{name: ["has already been taken"]} = errors_on(changeset)
      assert {:ok, _} = Roles.create(scope, other.id, %{name: "QA"})
    end

    test "an unknown or archived department is refused", %{scope: scope, dept: dept} do
      assert {:error, :not_found} = Roles.create(scope, Ecto.UUID.generate(), %{name: "QA"})
      assert {:error, :not_found} = Roles.create(scope, "nonsense", %{name: "QA"})

      {:ok, _} = Departments.archive(scope, dept.id)
      assert {:error, :archived} = Roles.create(scope, dept.id, %{name: "QA"})
    end

    test "needs departments:manage and the switch", %{
      workspace: workspace,
      scope: scope,
      dept: dept
    } do
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["member"])

      assert {:error, :forbidden} =
               Roles.create(workspace_scope(member, workspace), dept.id, %{name: "QA"})

      put_config(departments: [enabled: false])
      assert {:error, :disabled} = Roles.create(scope, dept.id, %{name: "QA"})
    end
  end

  describe "list/3 and get/2" do
    test "lists roles with how many people hold them", %{scope: scope, dept: dept} do
      qa = role!(scope, dept, "QA", 10)
      lead = role!(scope, dept, "Lead", 1)

      for _ <- 1..2 do
        user = confirmed_user_fixture()
        membership_fixture(%{id: scope.workspace.id}, user)
        {:ok, _} = Members.add(scope, dept.id, user.id, qa.id)
      end

      assert [%{name: "Lead", holders: 0}, %{name: "QA", holders: 2}] = Roles.list(scope, dept.id)
      assert [%{id: id}] = Roles.list(scope, dept.id) |> Enum.filter(&(&1.id == lead.id))
      assert id == lead.id
    end

    test "hides archived roles unless asked", %{scope: scope, dept: dept} do
      qa = role!(scope, dept, "QA")
      {:ok, _} = Roles.archive(scope, qa.id)

      assert Roles.list(scope, dept.id) == []
      assert [%{name: "QA"}] = Roles.list(scope, dept.id, status: :archived)
      assert [%{name: "QA"}] = Roles.list(scope, dept.id, status: :all)
    end

    test "get/2", %{scope: scope, dept: dept} do
      qa = role!(scope, dept, "QA")
      assert {:ok, %{name: "QA"}} = Roles.get(scope, qa.id)
      assert {:error, :not_found} = Roles.get(scope, Ecto.UUID.generate())
      assert {:error, :not_found} = Roles.get(scope, "nonsense")
    end

    test "an unknown department has no roles", %{scope: scope} do
      assert Roles.list(scope, Ecto.UUID.generate()) == []
      assert Roles.list(scope, "nonsense") == []
    end
  end

  describe "update/3" do
    test "renames and changes the limit", %{scope: scope, dept: dept} do
      qa = role!(scope, dept, "QA", 5)

      assert {:ok, %{name: "Quality", max_members: 8}} =
               Roles.update(scope, qa.id, %{name: "Quality", max_members: 8})

      assert "department_role.updated" in actions(scope)
    end

    test "keeping its own name is not a clash", %{scope: scope, dept: dept} do
      qa = role!(scope, dept, "QA")
      assert {:ok, _} = Roles.update(scope, qa.id, %{name: "QA", max_members: 3})
    end

    test "the limit cannot go below the people who hold the role", %{scope: scope, dept: dept} do
      qa = role!(scope, dept, "QA", 5)

      for _ <- 1..3 do
        user = confirmed_user_fixture()
        membership_fixture(%{id: scope.workspace.id}, user)
        {:ok, _} = Members.add(scope, dept.id, user.id, qa.id)
      end

      assert {:error, :over_capacity} = Roles.update(scope, qa.id, %{max_members: 2})
      assert {:ok, %{max_members: 3}} = Roles.update(scope, qa.id, %{max_members: 3})
      assert {:ok, %{max_members: nil}} = Roles.update(scope, qa.id, %{max_members: nil})
    end

    test "an unknown role is not found", %{scope: scope} do
      assert {:error, :not_found} = Roles.update(scope, Ecto.UUID.generate(), %{name: "X"})
    end
  end

  describe "archive/2 and restore/2" do
    test "archives and restores, and logs once", %{scope: scope, dept: dept} do
      qa = role!(scope, dept, "QA")

      assert {:ok, %{archived_at: %DateTime{}}} = Roles.archive(scope, qa.id)
      assert {:ok, _} = Roles.archive(scope, qa.id)
      assert {:ok, %{archived_at: nil}} = Roles.restore(scope, qa.id)
      assert {:ok, _} = Roles.restore(scope, qa.id)

      assert Enum.count(actions(scope), &(&1 == "department_role.archived")) == 1
      assert Enum.count(actions(scope), &(&1 == "department_role.restored")) == 1
    end

    test "restoring is refused while the department is archived", %{scope: scope, dept: dept} do
      qa = role!(scope, dept, "QA")
      {:ok, _} = Roles.archive(scope, qa.id)
      {:ok, _} = Departments.archive(scope, dept.id)

      assert {:error, :archived} = Roles.restore(scope, qa.id)
    end

    test "an unknown role is not found", %{scope: scope} do
      assert {:error, :not_found} = Roles.archive(scope, Ecto.UUID.generate())
      assert {:error, :not_found} = Roles.restore(scope, Ecto.UUID.generate())
    end
  end
end
