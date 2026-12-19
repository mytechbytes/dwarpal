defmodule HostAppWeb.WorkspaceLive.MembersDepartmentsTest do
  # async: false — turns on the departments config, which is global.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias Dwarpal.{Departments, Members}
  alias Dwarpal.Departments.Members, as: DepartmentMembers
  alias Dwarpal.Departments.Roles

  setup do
    original = Dwarpal.Config.get()
    Dwarpal.Config.load!(Keyword.put(original, :departments, enabled: true))
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme Traders", slug: "members-dept"})
    scope = workspace_scope(owner, workspace)

    ann = add_person(workspace, %{name: "Ann Archer"})
    bob = add_person(workspace, %{name: "Bob Baker"})
    cy = add_person(workspace, %{name: "Cy Cook"})

    {:ok, eng} = Departments.create(scope, %{name: "Engineering"})
    {:ok, support} = Departments.create(scope, %{name: "Support"})
    {:ok, dev} = Roles.create(scope, eng.id, %{name: "Dev"})
    {:ok, agent} = Roles.create(scope, support.id, %{name: "Agent"})
    {:ok, _} = DepartmentMembers.add(scope, eng.id, ann.id, dev.id)
    {:ok, _} = DepartmentMembers.add(scope, support.id, ann.id, agent.id)
    {:ok, _} = DepartmentMembers.add(scope, support.id, bob.id, agent.id)

    %{owner: owner, scope: scope, ann: ann, bob: bob, cy: cy, eng: eng, support: support}
  end

  defp add_person(workspace, attrs) do
    user = confirmed_user_fixture(attrs)
    membership_fixture(workspace, user, ["member"])
    user
  end

  test "shows each person's primary department and their manager",
       %{conn: conn, owner: owner, scope: scope, ann: ann, bob: bob} do
    {:ok, _} = Members.set_manager(scope, bob.id, ann.id)

    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/members-dept/members")

    assert has_element?(lv, "#member_department_#{ann.id}", "Engineering")
    assert has_element?(lv, "#member_department_#{ann.id}", "+1")
    assert has_element?(lv, "#member_department_#{bob.id}", "Support")
    refute has_element?(lv, "#member_department_#{bob.id}", "+1")
    assert has_element?(lv, "#member_manager_#{bob.id}", "Ann Archer")
    assert has_element?(lv, "#departments_link")
  end

  test "has none of it while the feature is off", %{conn: conn, owner: owner, ann: ann} do
    Dwarpal.Config.load!(Keyword.put(Dwarpal.Config.get(), :departments, enabled: false))

    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/members-dept/members")

    refute has_element?(lv, "#member_department_#{ann.id}")
    refute has_element?(lv, "#departments_link")
    refute has_element?(lv, "#change_manager_#{ann.id}")
  end

  test "filters by department", %{conn: conn, owner: owner, ann: ann, bob: bob, cy: cy, eng: eng} do
    {:ok, lv, _} =
      conn |> log_in_user(owner) |> live(~p"/w/members-dept/members?department[]=#{eng.id}")

    assert has_element?(lv, "#member_#{ann.id}")
    refute has_element?(lv, "#member_#{bob.id}")
    refute has_element?(lv, "#member_#{cy.id}")
    assert has_element?(lv, "#applied_filters", "Engineering")
  end

  test "sets and clears a manager from the drawer",
       %{conn: conn, owner: owner, scope: scope, ann: ann, bob: bob} do
    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/members-dept/members")

    lv |> element("#change_manager_#{bob.id}") |> render_click()
    assert has_element?(lv, "#manager_form")

    lv |> form("#manager_form", %{"manager_id" => ann.id}) |> render_submit()
    assert render(lv) =~ "Manager saved."
    assert {:ok, %{user: %{id: id}}} = Members.manager(scope, bob.id)
    assert id == ann.id

    lv |> element("#change_manager_#{bob.id}") |> render_click()
    lv |> form("#manager_form", %{"manager_id" => ""}) |> render_submit()
    assert {:ok, nil} = Members.manager(scope, bob.id)
  end

  test "the manager list leaves out the person and everyone below them",
       %{conn: conn, owner: owner, scope: scope, ann: ann, bob: bob, cy: cy} do
    {:ok, _} = Members.set_manager(scope, bob.id, ann.id)
    {:ok, _} = Members.set_manager(scope, cy.id, bob.id)

    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/members-dept/members")
    lv |> element("#change_manager_#{ann.id}") |> render_click()

    refute has_element?(lv, "#manager_id option[value='#{ann.id}']")
    refute has_element?(lv, "#manager_id option[value='#{bob.id}']")
    refute has_element?(lv, "#manager_id option[value='#{cy.id}']")
    assert has_element?(lv, "#manager_id option[value='#{owner.id}']")
  end

  test "a plain member sees the columns but no manager button",
       %{conn: conn, scope: scope, ann: ann} do
    member = add_person(%{id: scope.workspace.id}, %{name: "Plain Person"})

    {:ok, lv, _} = conn |> log_in_user(member) |> live(~p"/w/members-dept/members")

    assert has_element?(lv, "#member_department_#{ann.id}", "Engineering")
    refute has_element?(lv, "#change_manager_#{ann.id}")
  end
end
