defmodule Dwarpal.DepartmentsTest do
  # async: false, because it turns the departments config on, which is global.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Audit, Departments}

  setup do
    put_config(
      departments: [enabled: true, max_depth: 4],
      roles: [owner: :all, member: [], manager: ["departments:manage"]]
    )

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner)
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp create!(scope, name, parent \\ nil) do
    {:ok, department} = Departments.create(scope, %{name: name, parent_id: parent && parent.id})
    department
  end

  defp names(list), do: Enum.map(list, & &1.name)

  defp actions(scope), do: scope |> Audit.list() |> Enum.map(& &1.action)

  describe "create/2" do
    test "creates a top-level department and a child", %{scope: scope} do
      assert {:ok, eng} = Departments.create(scope, %{name: "Engineering", code: "ENG"})
      assert eng.parent_id == nil
      assert eng.code == "ENG"

      assert {:ok, platform} = Departments.create(scope, %{name: "Platform", parent_id: eng.id})
      assert platform.parent_id == eng.id
    end

    test "accepts string keys", %{scope: scope} do
      assert {:ok, %{name: "Support"}} = Departments.create(scope, %{"name" => "Support"})
    end

    test "returns a changeset for a missing name", %{scope: scope} do
      assert {:error, changeset} = Departments.create(scope, %{})
      assert %{name: ["can't be blank"]} = errors_on(changeset)
    end

    test "a taken name returns a changeset and the transaction stays usable", %{scope: scope} do
      create!(scope, "Engineering")

      assert {:error, changeset} = Departments.create(scope, %{name: "engineering"})
      assert %{name: ["has already been taken"]} = errors_on(changeset)
      assert {:ok, _} = Departments.create(scope, %{name: "Support"})
    end

    test "the same name is fine under a different parent", %{scope: scope} do
      a = create!(scope, "A")
      b = create!(scope, "B")
      create!(scope, "Platform", a)

      assert {:ok, _} = Departments.create(scope, %{name: "Platform", parent_id: b.id})
    end

    test "a taken code returns a changeset", %{scope: scope} do
      {:ok, _} = Departments.create(scope, %{name: "One", code: "X"})

      assert {:error, changeset} = Departments.create(scope, %{name: "Two", code: "x"})
      assert %{code: ["has already been taken"]} = errors_on(changeset)
    end

    test "an unknown parent is not found", %{scope: scope} do
      assert {:error, :not_found} =
               Departments.create(scope, %{name: "A", parent_id: Ecto.UUID.generate()})
    end

    test "a parent in another workspace is not found", %{scope: scope} do
      other = workspace_fixture()
      foreign = create!(workspace_scope(other |> owner_of(), other), "Foreign")

      assert {:error, :not_found} = Departments.create(scope, %{name: "A", parent_id: foreign.id})
    end

    test "an archived parent is refused", %{scope: scope} do
      parent = create!(scope, "Old")
      {:ok, _} = Departments.archive(scope, parent.id)

      assert {:error, :archived} = Departments.create(scope, %{name: "A", parent_id: parent.id})
    end

    test "the tree may be max_depth levels deep and no deeper", %{scope: scope} do
      l1 = create!(scope, "L1")
      l2 = create!(scope, "L2", l1)
      l3 = create!(scope, "L3", l2)
      l4 = create!(scope, "L4", l3)

      assert {:error, :too_deep} = Departments.create(scope, %{name: "L5", parent_id: l4.id})
    end

    test "is audited", %{scope: scope} do
      create!(scope, "Engineering")
      assert "department.created" in actions(scope)
    end
  end

  describe "permissions and the switch" do
    test "a plain member can read but not change", %{workspace: workspace, scope: scope} do
      create!(scope, "Engineering")
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["member"])
      member_scope = workspace_scope(member, workspace)

      assert names(Departments.list(member_scope)) == ["Engineering"]
      assert {:error, :forbidden} = Departments.create(member_scope, %{name: "X"})
    end

    test "a role with departments:manage can change", %{workspace: workspace} do
      user = confirmed_user_fixture()
      membership_fixture(workspace, user, ["manager"])

      assert {:ok, _} = Departments.create(workspace_scope(user, workspace), %{name: "X"})
    end

    test "changes are refused while the feature is off", %{scope: scope} do
      dept = create!(scope, "Engineering")
      put_config(departments: [enabled: false])

      assert {:error, :disabled} = Departments.create(scope, %{name: "X"})
      assert {:error, :disabled} = Departments.update(scope, dept.id, %{name: "Y"})
      assert {:error, :disabled} = Departments.move(scope, dept.id, nil)
      assert {:error, :disabled} = Departments.archive(scope, dept.id)
      assert {:error, :disabled} = Departments.restore(scope, dept.id)
      assert names(Departments.list(scope)) == ["Engineering"]
    end
  end

  describe "update/3" do
    test "changes the name and code, and logs it", %{scope: scope} do
      dept = create!(scope, "Eng")

      assert {:ok, updated} =
               Departments.update(scope, dept.id, %{name: "Engineering", code: "E"})

      assert updated.name == "Engineering"
      assert updated.code == "E"
      assert "department.updated" in actions(scope)
    end

    test "ignores the parent and the workspace", %{scope: scope} do
      a = create!(scope, "A")
      b = create!(scope, "B")

      assert {:ok, updated} =
               Departments.update(scope, b.id, %{
                 name: "B2",
                 parent_id: a.id,
                 workspace_id: Ecto.UUID.generate()
               })

      assert updated.parent_id == nil
    end

    test "keeping its own name is not a clash", %{scope: scope} do
      dept = create!(scope, "Engineering")
      assert {:ok, _} = Departments.update(scope, dept.id, %{name: "Engineering", code: "E"})
    end

    test "a name taken by a sibling is refused", %{scope: scope} do
      create!(scope, "A")
      b = create!(scope, "B")

      assert {:error, changeset} = Departments.update(scope, b.id, %{name: "a"})
      assert %{name: ["has already been taken"]} = errors_on(changeset)
    end

    test "an unknown department is not found", %{scope: scope} do
      assert {:error, :not_found} = Departments.update(scope, Ecto.UUID.generate(), %{name: "X"})
      assert {:error, :not_found} = Departments.update(scope, "nonsense", %{name: "X"})
    end
  end

  describe "move/3" do
    test "moves a department with its children", %{scope: scope} do
      a = create!(scope, "A")
      b = create!(scope, "B")
      child = create!(scope, "Child", b)

      assert {:ok, moved} = Departments.move(scope, b.id, a.id)
      assert moved.parent_id == a.id
      assert [%{id: id}] = Departments.children(scope, b.id)
      assert id == child.id
      assert "department.moved" in actions(scope)
    end

    test "moves to the top level", %{scope: scope} do
      a = create!(scope, "A")
      b = create!(scope, "B", a)

      assert {:ok, %{parent_id: nil}} = Departments.move(scope, b.id, nil)
    end

    test "moving to the same parent changes nothing and logs nothing", %{scope: scope} do
      a = create!(scope, "A")
      b = create!(scope, "B", a)

      assert {:ok, _} = Departments.move(scope, b.id, a.id)
      refute "department.moved" in actions(scope)
    end

    test "under itself or a descendant is a cycle", %{scope: scope} do
      a = create!(scope, "A")
      b = create!(scope, "B", a)
      c = create!(scope, "C", b)

      assert {:error, :cycle} = Departments.move(scope, a.id, a.id)
      assert {:error, :cycle} = Departments.move(scope, a.id, c.id)
      assert {:error, :cycle} = Departments.move(scope, b.id, c.id)
    end

    test "is refused when the moved subtree would pass the depth limit", %{scope: scope} do
      a = create!(scope, "A")
      b = create!(scope, "B", a)
      c = create!(scope, "C", b)
      x = create!(scope, "X")
      y = create!(scope, "Y", x)
      _w = create!(scope, "W", y)

      # Y and W (2 levels) under B (level 2) end at level 4: allowed.
      assert {:ok, _} = Departments.move(scope, y.id, b.id)
      # Move them under C (level 3) and W would be level 5.
      assert {:error, :too_deep} = Departments.move(scope, y.id, c.id)
      # A lone department fits under C.
      assert {:ok, _} = Departments.move(scope, x.id, c.id)
    end

    test "a name already used by a sibling at the new parent is refused", %{scope: scope} do
      a = create!(scope, "A")
      create!(scope, "Same", a)
      other = create!(scope, "Same")

      assert {:error, changeset} = Departments.move(scope, other.id, a.id)
      assert %{name: ["has already been taken"]} = errors_on(changeset)
    end

    test "an archived or unknown parent is refused", %{scope: scope} do
      a = create!(scope, "A")
      old = create!(scope, "Old")
      {:ok, _} = Departments.archive(scope, old.id)

      assert {:error, :archived} = Departments.move(scope, a.id, old.id)
      assert {:error, :not_found} = Departments.move(scope, a.id, Ecto.UUID.generate())
      assert {:error, :not_found} = Departments.move(scope, Ecto.UUID.generate(), nil)
    end
  end

  describe "archive/2 and restore/2" do
    test "archives, hides from the default list and restores", %{scope: scope} do
      dept = create!(scope, "A")

      assert {:ok, archived} = Departments.archive(scope, dept.id)
      assert archived.archived_at
      assert Departments.list(scope) == []
      assert names(Departments.list(scope, status: :archived)) == ["A"]
      assert names(Departments.list(scope, status: :all)) == ["A"]

      assert {:ok, restored} = Departments.restore(scope, dept.id)
      assert restored.archived_at == nil
      assert names(Departments.list(scope)) == ["A"]
      assert "department.archived" in actions(scope)
      assert "department.restored" in actions(scope)
    end

    test "archiving again, or restoring an active one, changes and logs nothing", %{scope: scope} do
      dept = create!(scope, "A")
      assert {:ok, _} = Departments.restore(scope, dept.id)
      {:ok, _} = Departments.archive(scope, dept.id)
      assert {:ok, _} = Departments.archive(scope, dept.id)

      assert Enum.count(actions(scope), &(&1 == "department.archived")) == 1
      refute "department.restored" in actions(scope)
    end

    test "is refused while it has active children", %{scope: scope} do
      parent = create!(scope, "Parent")
      child = create!(scope, "Child", parent)

      assert {:error, :has_children} = Departments.archive(scope, parent.id)

      {:ok, _} = Departments.archive(scope, child.id)
      assert {:ok, _} = Departments.archive(scope, parent.id)
    end

    test "restoring is refused while the parent is archived", %{scope: scope} do
      parent = create!(scope, "Parent")
      child = create!(scope, "Child", parent)
      {:ok, _} = Departments.archive(scope, child.id)
      {:ok, _} = Departments.archive(scope, parent.id)

      assert {:error, :archived} = Departments.restore(scope, child.id)
      {:ok, _} = Departments.restore(scope, parent.id)
      assert {:ok, _} = Departments.restore(scope, child.id)
    end

    test "an unknown department is not found", %{scope: scope} do
      assert {:error, :not_found} = Departments.archive(scope, Ecto.UUID.generate())
      assert {:error, :not_found} = Departments.restore(scope, Ecto.UUID.generate())
    end
  end

  describe "reading" do
    setup %{scope: scope} do
      eng = create!(scope, "Engineering")
      platform = create!(scope, "Platform", eng)
      infra = create!(scope, "Infra", platform)
      ops = create!(scope, "Ops", eng)
      support = create!(scope, "Support")
      %{eng: eng, platform: platform, infra: infra, ops: ops, support: support}
    end

    test "list/2 is sorted and can filter by parent", %{scope: scope, eng: eng} do
      assert names(Departments.list(scope)) == [
               "Engineering",
               "Infra",
               "Ops",
               "Platform",
               "Support"
             ]

      assert names(Departments.list(scope, parent_id: nil)) == ["Engineering", "Support"]
      assert names(Departments.list(scope, parent_id: eng.id)) == ["Ops", "Platform"]
    end

    test "tree/2 nests the departments", %{scope: scope} do
      assert [
               %{
                 department: %{name: "Engineering"},
                 children: [
                   %{department: %{name: "Ops"}, children: []},
                   %{
                     department: %{name: "Platform"},
                     children: [%{department: %{name: "Infra"}, children: []}]
                   }
                 ]
               },
               %{department: %{name: "Support"}, children: []}
             ] = Departments.tree(scope)
    end

    test "tree/2 shows an archived department whose parent is hidden at the top", %{
      scope: scope,
      infra: infra
    } do
      {:ok, _} = Departments.archive(scope, infra.id)

      assert [%{department: %{name: "Infra"}, children: []}] =
               Departments.tree(scope, status: :archived)
    end

    test "get/2", %{scope: scope, eng: eng} do
      assert {:ok, %{name: "Engineering"}} = Departments.get(scope, eng.id)
      assert {:error, :not_found} = Departments.get(scope, Ecto.UUID.generate())
      assert {:error, :not_found} = Departments.get(scope, "nonsense")
    end

    test "children, ancestors and descendants", %{
      scope: scope,
      eng: eng,
      platform: platform,
      infra: infra
    } do
      assert names(Departments.children(scope, eng.id)) == ["Ops", "Platform"]
      assert names(Departments.ancestors(scope, infra.id)) == ["Engineering", "Platform"]
      assert Departments.ancestors(scope, eng.id) == []
      assert names(Departments.descendants(scope, eng.id)) == ["Infra", "Ops", "Platform"]
      assert names(Departments.descendants(scope, platform.id)) == ["Infra"]
      assert Departments.children(scope, "nonsense") == []
      assert Departments.descendants(scope, "nonsense") == []
    end

    test "another workspace's departments are not visible", %{scope: scope} do
      other = workspace_fixture()
      other_scope = workspace_scope(owner_of(other), other)
      create!(other_scope, "Theirs")

      refute "Theirs" in names(Departments.list(scope, status: :all))
    end
  end

  defp owner_of(workspace) do
    Dwarpal.TestRepo.one!(
      from m in Dwarpal.Workspaces.Membership,
        where: m.workspace_id == ^workspace.id,
        join: u in assoc(m, :user),
        select: u
    )
  end
end
