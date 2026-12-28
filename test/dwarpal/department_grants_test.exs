defmodule Dwarpal.DepartmentGrantsTest do
  # async: false — switches departments on.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Departments, Members, Workspaces}
  alias Dwarpal.Departments.Members, as: DepartmentMembers
  alias Dwarpal.Departments.Roles

  setup do
    put_config(departments: [enabled: true], roles: roles())

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "grants"})
    person = confirmed_user_fixture()
    membership_fixture(workspace, person, ["member"])
    scope = scope_of(owner)

    {:ok, sales} = Departments.create(scope, %{name: "Sales"})
    {:ok, field} = Departments.create(scope, %{name: "Field", parent_id: sales.id})
    {:ok, rep} = Roles.create(scope, field.id, %{name: "Rep"})

    %{owner: owner, person: person, scope: scope, sales: sales, field: field, rep: rep}
  end

  defp roles do
    [
      owner: :all,
      admin: ["members:manage", "departments:manage"],
      manager: ["report:read"],
      organiser: ["departments:manage"],
      member: [],
      viewer: []
    ]
  end

  defp scope_of(user) do
    {:ok, scope} = Workspaces.load_scope(user, "grants")
    scope
  end

  defp inherited(scope, user) do
    {:ok, member} = Members.get(scope, user.id)
    member.inherited_roles
  end

  test "members of a department and of those under it hold its roles", context do
    %{scope: scope, person: person, sales: sales, field: field, rep: rep} = context
    {:ok, _} = DepartmentMembers.add(scope, field.id, person.id, rep.id)
    refute Dwarpal.can?(scope_of(person), "report:read")

    assert {:ok, _} = Departments.set_roles(scope, sales.id, ["manager"])

    assert inherited(scope, person) == ["manager"]
    assert Dwarpal.can?(scope_of(person), "report:read")

    {:ok, _} = DepartmentMembers.remove(scope, field.id, person.id)
    assert inherited(scope, person) == []
    refute Dwarpal.can?(scope_of(person), "report:read")
  end

  test "joining later, moving and archiving keep the roles in step", context do
    %{scope: scope, person: person, sales: sales, field: field, rep: rep} = context
    {:ok, _} = Departments.set_roles(scope, sales.id, ["manager"])

    {:ok, _} = DepartmentMembers.add(scope, field.id, person.id, rep.id)
    assert inherited(scope, person) == ["manager"]

    {:ok, _} = Departments.move(scope, field.id, nil)
    assert inherited(scope, person) == []

    {:ok, _} = Departments.move(scope, field.id, sales.id)
    assert inherited(scope, person) == ["manager"]

    {:ok, _} = Departments.archive(scope, field.id)
    assert inherited(scope, person) == []

    {:ok, _} = Departments.restore(scope, field.id)
    assert inherited(scope, person) == ["manager"]
  end

  test "owner can never be linked", %{scope: scope, sales: sales} do
    assert Departments.set_roles(scope, sales.id, ["owner"]) == {:error, :forbidden}
    assert Departments.set_roles(scope, sales.id, ["nobody"]) == {:error, :unknown_role}
  end

  test "managing departments alone gives no way to hand out roles", context do
    %{scope: scope, person: person, field: field, rep: rep, sales: sales} = context
    organiser = confirmed_user_fixture()
    membership_fixture(scope.workspace, organiser, ["organiser"])
    {:ok, _} = Departments.set_roles(scope, sales.id, ["admin"])
    theirs = scope_of(organiser)

    assert Departments.set_roles(theirs, field.id, ["admin"]) == {:error, :forbidden}
    assert DepartmentMembers.add(theirs, field.id, organiser.id, rep.id) == {:error, :forbidden}
    assert Departments.move(theirs, field.id, nil) == {:error, :forbidden}
    assert inherited(scope, person) == []
  end
end
