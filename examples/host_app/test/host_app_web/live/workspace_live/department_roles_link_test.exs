defmodule HostAppWeb.WorkspaceLive.DepartmentRolesLinkTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias Dwarpal.Departments
  alias Dwarpal.Departments.Members, as: DepartmentMembers
  alias Dwarpal.Departments.Roles

  test "an owner links a department to a role, and members show it", %{conn: conn} do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "linked"})
    person = confirmed_user_fixture()
    membership_fixture(workspace, person, ["member"])
    scope = workspace_scope(owner, workspace)

    {:ok, sales} = Departments.create(scope, %{name: "Sales"})
    {:ok, rep} = Roles.create(scope, sales.id, %{name: "Rep"})
    {:ok, _} = DepartmentMembers.add(scope, sales.id, person.id, rep.id)
    conn = log_in_user(conn, owner)

    {:ok, lv, _} = live(conn, ~p"/w/linked/departments/#{sales.id}/roles")
    lv |> form("#workspace_roles_form", %{"roles" => ["manager"]}) |> render_submit()

    {:ok, lv, _} = live(conn, ~p"/w/linked/members")
    assert has_element?(lv, "#member_#{person.id} #inherited_role_#{person.id}_manager")
  end
end
