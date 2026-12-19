defmodule HostAppWeb.WorkspaceLive.DepartmentsTest do
  # async: false — turns on the departments config, which is global.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias Dwarpal.{Departments, Members}
  alias Dwarpal.Departments.Members, as: DepartmentMembers
  alias Dwarpal.Departments.Roles

  setup do
    original = Dwarpal.Config.get()
    Dwarpal.Config.load!(Keyword.put(original, :departments, enabled: true, max_depth: 3))
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme Traders", slug: "dept-host"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp add_person(workspace, attrs \\ %{}) do
    user = confirmed_user_fixture(attrs)
    membership_fixture(workspace, user, ["member"])
    user
  end

  defp department!(scope, name, parent \\ nil) do
    {:ok, department} = Departments.create(scope, %{name: name, parent_id: parent && parent.id})
    department
  end

  describe "the list" do
    test "says so when there are none, and offers a first one", %{conn: conn, owner: owner} do
      {:ok, lv, html} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments")

      assert html =~ "No departments yet"
      assert has_element?(lv, "#new_department_link")
    end

    test "is not available while the feature is off", %{conn: conn, owner: owner} do
      Dwarpal.Config.load!(Keyword.put(Dwarpal.Config.get(), :departments, enabled: false))

      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments")
      assert has_element?(lv, "#departments_unavailable")
      refute has_element?(lv, "#department_search")
    end

    test "shows the tree, nested and collapsible", %{conn: conn, owner: owner, scope: scope} do
      eng = department!(scope, "Engineering")
      platform = department!(scope, "Platform", eng)
      department!(scope, "Support")

      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments")

      assert has_element?(lv, "#department_#{eng.id}", "Engineering")
      assert has_element?(lv, "#department_#{platform.id}", "Platform")
      assert has_element?(lv, "#department_count", "3 departments")

      lv |> element("#department_#{eng.id} button[aria-expanded]") |> render_click()
      refute has_element?(lv, "#department_#{platform.id}")

      lv |> element("#department_#{eng.id} button[aria-expanded]") |> render_click()
      assert has_element?(lv, "#department_#{platform.id}")
    end

    test "searches by name or code, keeping the departments above a match",
         %{conn: conn, owner: owner, scope: scope} do
      eng = department!(scope, "Engineering")
      platform = department!(scope, "Platform", eng)
      support = department!(scope, "Support")

      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments")

      lv |> element("#department_search") |> render_change(%{"q" => "platf"})
      assert_patch(lv, ~p"/w/dept-host/departments?q=platf")
      assert has_element?(lv, "#department_#{platform.id}")
      assert has_element?(lv, "#department_#{eng.id}")
      refute has_element?(lv, "#department_#{support.id}")

      {:ok, lv, html} = live(log_in_user(conn, owner), ~p"/w/dept-host/departments?q=zzz")
      assert html =~ "No departments match"
      refute has_element?(lv, "#departments")
    end

    test "shows archived ones on request, and restores them",
         %{conn: conn, owner: owner, scope: scope} do
      old = department!(scope, "Old")
      {:ok, _} = Departments.archive(scope, old.id)
      conn = log_in_user(conn, owner)

      {:ok, lv, _} = live(conn, ~p"/w/dept-host/departments")
      refute has_element?(lv, "#department_#{old.id}")

      {:ok, lv, _} = live(conn, ~p"/w/dept-host/departments?status=archived")
      assert has_element?(lv, "#department_#{old.id}", "Archived")

      lv |> element("#department_actions_#{old.id} button", "Restore") |> render_click()
      assert render(lv) =~ "Department restored."
      assert {:ok, %{archived_at: nil}} = Departments.get(scope, old.id)
    end

    test "archives from the list, and says why when it cannot",
         %{conn: conn, owner: owner, scope: scope} do
      eng = department!(scope, "Engineering")
      department!(scope, "Platform", eng)
      support = department!(scope, "Support")

      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments")

      lv |> element("#department_actions_#{eng.id} button", "Archive") |> render_click()
      assert render(lv) =~ "Archive or move its departments first."

      lv |> element("#department_actions_#{support.id} button", "Archive") |> render_click()
      assert render(lv) =~ "Department archived."
    end

    test "a plain member can read but not change", %{
      conn: conn,
      workspace: workspace,
      scope: scope
    } do
      eng = department!(scope, "Engineering")
      member = add_person(workspace)

      {:ok, lv, _} = conn |> log_in_user(member) |> live(~p"/w/dept-host/departments")

      assert has_element?(lv, "#department_#{eng.id}", "Engineering")
      refute has_element?(lv, "#new_department_link")
      refute has_element?(lv, "#department_actions_#{eng.id}")
    end

    test "the sidebar links to it only while the feature is on", %{conn: conn, owner: owner} do
      {:ok, _lv, html} = conn |> log_in_user(owner) |> live(~p"/w/dept-host")
      assert html =~ "/w/dept-host/departments"

      Dwarpal.Config.load!(Keyword.put(Dwarpal.Config.get(), :departments, enabled: false))
      {:ok, _lv, html} = conn |> log_in_user(owner) |> live(~p"/w/dept-host")
      refute html =~ "/w/dept-host/departments"
    end

    test "reads in the language the person saved", %{conn: conn, owner: owner, scope: scope} do
      department!(scope, "Engineering")
      {:ok, owner} = Dwarpal.Accounts.update_user_profile(owner, %{locale: "hi-IN"})

      {:ok, _lv, html} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments")

      assert html =~ "विभाग"
      assert html =~ "नया विभाग"
      refute html =~ "New department"
      assert html =~ "1 विभाग"
    end

    test "is closed to people outside the workspace", %{conn: conn} do
      stranger = confirmed_user_fixture()

      assert_raise Dwarpal.Workspaces.NotFoundError, fn ->
        conn |> log_in_user(stranger) |> live(~p"/w/dept-host/departments")
      end
    end
  end

  describe "the form" do
    test "creates a department, then one inside it", %{conn: conn, owner: owner, scope: scope} do
      conn = log_in_user(conn, owner)
      {:ok, lv, _} = live(conn, ~p"/w/dept-host/departments/new")

      {:ok, show, html} =
        lv
        |> form("#department_form", department: %{name: "Engineering", code: "ENG"})
        |> render_submit()
        |> follow_redirect(conn)

      assert html =~ "Department created."
      assert has_element?(show, "h1", "Engineering")
      [eng] = Departments.list(scope)

      {:ok, lv, _} = live(conn, ~p"/w/dept-host/departments/new")

      {:ok, _show, _} =
        lv
        |> form("#department_form", department: %{name: "Platform", parent_id: eng.id})
        |> render_submit()
        |> follow_redirect(conn)

      assert [%{name: "Platform"}] = Departments.children(scope, eng.id)
    end

    test "shows what is wrong", %{conn: conn, owner: owner, scope: scope} do
      department!(scope, "Engineering")
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/new")

      html = lv |> form("#department_form", department: %{name: "engineering"}) |> render_submit()
      assert html =~ "has already been taken"

      html = lv |> form("#department_form", department: %{name: ""}) |> render_submit()
      assert html =~ "can&#39;t be blank"
    end

    test "edits the name and moves it", %{conn: conn, owner: owner, scope: scope} do
      a = department!(scope, "A")
      b = department!(scope, "B")
      conn = log_in_user(conn, owner)

      {:ok, lv, _} = live(conn, ~p"/w/dept-host/departments/#{b.id}/edit")

      {:ok, _show, html} =
        lv
        |> form("#department_form", department: %{name: "B2", parent_id: a.id})
        |> render_submit()
        |> follow_redirect(conn)

      assert html =~ "Department saved."
      assert {:ok, %{name: "B2", parent_id: parent}} = Departments.get(scope, b.id)
      assert parent == a.id
    end

    test "the parent list leaves out the department, what is below it and what is too deep",
         %{conn: conn, owner: owner, scope: scope} do
      a = department!(scope, "A")
      b = department!(scope, "B", a)
      c = department!(scope, "C", b)
      other = department!(scope, "Other")

      {:ok, lv, _} =
        conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/#{b.id}/edit")

      option = fn department -> "#department_parent_id option[value='#{department.id}']" end

      assert has_element?(lv, option.(a))
      assert has_element?(lv, option.(other))
      refute has_element?(lv, option.(b))
      refute has_element?(lv, option.(c))

      # B has one level below it, so with a limit of 3 it fits under a top-level
      # department but not under a second-level one.
      {:ok, lv, _} =
        conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/#{other.id}/edit")

      assert has_element?(lv, option.(a))
      refute has_element?(lv, option.(c))
    end

    test "a plain member is refused", %{conn: conn, workspace: workspace} do
      member = add_person(workspace)

      assert_raise Dwarpal.ForbiddenError, fn ->
        conn |> log_in_user(member) |> live(~p"/w/dept-host/departments/new")
      end
    end
  end

  describe "a department" do
    setup %{scope: scope} do
      eng = department!(scope, "Engineering")
      {:ok, qa} = Roles.create(scope, eng.id, %{name: "QA", max_members: 2})
      {:ok, pm} = Roles.create(scope, eng.id, %{name: "Project Manager", max_members: 1})
      %{eng: eng, qa: qa, pm: pm}
    end

    test "adds people, and a full role cannot be chosen",
         %{conn: conn, owner: owner, workspace: workspace, scope: scope, eng: eng, pm: pm} do
      ann = add_person(workspace, %{name: "Ann"})
      bob = add_person(workspace, %{name: "Bob"})
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/#{eng.id}")

      lv
      |> form("#add_member_form", member: %{user_id: ann.id, role_id: pm.id, primary: "true"})
      |> render_submit()

      html = render(lv)
      assert html =~ "Person added."
      assert has_element?(lv, "#people", "Primary")
      assert html =~ "Project Manager (full, 1 of 1)"

      lv
      |> form("#add_member_form", member: %{user_id: bob.id, role_id: pm.id})
      |> render_submit()

      assert render(lv) =~ "That role is full."
      assert [_one] = DepartmentMembers.list(scope, eng.id)
    end

    test "changes a role, sets the primary department and removes someone",
         %{conn: conn, owner: owner, workspace: workspace, scope: scope, eng: eng, qa: qa, pm: pm} do
      ann = add_person(workspace, %{name: "Ann"})
      support = department!(scope, "Support")
      {:ok, agent} = Roles.create(scope, support.id, %{name: "Agent"})
      {:ok, one} = DepartmentMembers.add(scope, eng.id, ann.id, qa.id)
      {:ok, _} = DepartmentMembers.add(scope, support.id, ann.id, agent.id)

      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/#{eng.id}")

      lv
      |> form("#role_form_#{one.id}", %{"user_id" => ann.id, "role_id" => pm.id})
      |> render_change()

      assert render(lv) =~ "Role changed."
      assert [%{department_role_id: id}] = DepartmentMembers.list(scope, eng.id)
      assert id == pm.id

      {:ok, lv, _} =
        conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/#{support.id}")

      lv
      |> element("#person_actions_#{support_row(scope, support, ann)} button", "Make primary")
      |> render_click()

      assert render(lv) =~ "Primary department changed."
      assert [%{department: %{name: "Support"}}, _] = DepartmentMembers.for_user(scope, ann.id)

      lv
      |> element("#person_actions_#{support_row(scope, support, ann)} button", "Remove")
      |> render_click()

      assert render(lv) =~ "Person removed."
      assert DepartmentMembers.list(scope, support.id) == []
    end

    test "can include the people in sub-departments",
         %{conn: conn, owner: owner, workspace: workspace, scope: scope, eng: eng} do
      platform = department!(scope, "Platform", eng)
      {:ok, dev} = Roles.create(scope, platform.id, %{name: "Dev"})
      bob = add_person(workspace, %{name: "Bob"})
      {:ok, _} = DepartmentMembers.add(scope, platform.id, bob.id, dev.id)

      conn = log_in_user(conn, owner)
      {:ok, lv, _} = live(conn, ~p"/w/dept-host/departments/#{eng.id}")
      assert has_element?(lv, "#people_count", "0 people")

      {:ok, lv, _} = live(conn, ~p"/w/dept-host/departments/#{eng.id}?sub=1")
      assert has_element?(lv, "#people_count", "1 person")
      assert has_element?(lv, "#people", "Platform")
    end

    test "manages its roles", %{conn: conn, owner: owner, scope: scope, eng: eng, qa: qa} do
      {:ok, lv, _} =
        conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/#{eng.id}/roles")

      assert has_element?(lv, "#role_#{qa.id}", "QA")

      lv |> form("#role_form", role: %{name: "Designer", max_members: "3"}) |> render_submit()
      assert render(lv) =~ "Role saved."

      assert Enum.any?(
               Roles.list(scope, eng.id),
               &(&1.name == "Designer" and &1.max_members == 3)
             )

      lv |> element("#role_actions_#{qa.id} button", "Edit") |> render_click()
      lv |> form("#role_form", role: %{name: "Quality", max_members: ""}) |> render_submit()
      assert {:ok, %{name: "Quality", max_members: nil}} = Roles.get(scope, qa.id)

      lv |> element("#role_actions_#{qa.id} button", "Archive") |> render_click()
      assert render(lv) =~ "Role archived."
      assert has_element?(lv, "#role_#{qa.id}", "Archived")

      lv |> element("#role_actions_#{qa.id} button", "Restore") |> render_click()
      assert {:ok, %{archived_at: nil}} = Roles.get(scope, qa.id)
    end

    test "the limit cannot go below the people who hold the role",
         %{conn: conn, owner: owner, workspace: workspace, scope: scope, eng: eng, qa: qa} do
      for _ <- 1..2 do
        {:ok, _} = DepartmentMembers.add(scope, eng.id, add_person(workspace).id, qa.id)
      end

      {:ok, lv, _} =
        conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/#{eng.id}/roles")

      lv |> element("#role_actions_#{qa.id} button", "Edit") |> render_click()
      lv |> form("#role_form", role: %{name: "QA", max_members: "1"}) |> render_submit()

      assert render(lv) =~ "More people hold that role than the limit allows."
    end

    test "archiving it shows the badge and stops new people",
         %{conn: conn, owner: owner, scope: scope, eng: eng} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/#{eng.id}")

      lv |> element("#archive_department") |> render_click()
      assert has_element?(lv, "#archived_badge")
      refute has_element?(lv, "#add_member_form")

      lv |> element("#restore_department") |> render_click()
      assert has_element?(lv, "#add_member_form")
      assert {:ok, %{archived_at: nil}} = Departments.get(scope, eng.id)
    end

    test "a plain member sees the people but no controls",
         %{conn: conn, workspace: workspace, scope: scope, eng: eng, qa: qa} do
      ann = add_person(workspace, %{name: "Ann"})
      {:ok, _} = DepartmentMembers.add(scope, eng.id, ann.id, qa.id)
      member = add_person(workspace)

      {:ok, lv, _} = conn |> log_in_user(member) |> live(~p"/w/dept-host/departments/#{eng.id}")

      assert has_element?(lv, "#people", "Ann")
      refute has_element?(lv, "#add_member_form")
      refute has_element?(lv, "#archive_department")
      refute has_element?(lv, "#edit_department_link")
    end

    test "shows the manager, and the path above the department",
         %{conn: conn, owner: owner, workspace: workspace, scope: scope, eng: eng, qa: qa} do
      platform = department!(scope, "Platform", eng)
      {:ok, dev} = Roles.create(scope, platform.id, %{name: "Dev"})
      boss = add_person(workspace, %{name: "Boss Person"})
      ann = add_person(workspace, %{name: "Ann"})
      {:ok, _} = DepartmentMembers.add(scope, platform.id, ann.id, dev.id)
      {:ok, _} = Members.set_manager(scope, ann.id, boss.id)
      _ = qa

      {:ok, lv, _} =
        conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/#{platform.id}")

      assert has_element?(lv, "#department_path", "Engineering")
      assert has_element?(lv, "#people", "Boss Person")
    end

    test "an unknown department goes back to the list", %{conn: conn, owner: owner} do
      assert {:error, {:live_redirect, %{to: "/w/dept-host/departments"}}} =
               conn
               |> log_in_user(owner)
               |> live(~p"/w/dept-host/departments/#{Ecto.UUID.generate()}")
    end
  end

  describe "the reporting tab" do
    setup %{workspace: workspace, scope: scope} do
      boss = add_person(workspace, %{name: "Beth Boss"})
      lead = add_person(workspace, %{name: "Lee Lead"})
      dev = add_person(workspace, %{name: "Dana Dev"})
      {:ok, _} = Members.set_manager(scope, lead.id, boss.id)
      {:ok, _} = Members.set_manager(scope, dev.id, lead.id)

      eng = department!(scope, "Engineering")
      {:ok, role} = Roles.create(scope, eng.id, %{name: "Lead"})
      {:ok, _} = DepartmentMembers.add(scope, eng.id, lead.id, role.id)

      %{boss: boss, lead: lead, dev: dev}
    end

    test "starts with the people nobody manages, and opens a branch",
         %{conn: conn, owner: owner, boss: boss, lead: lead, dev: dev} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/reporting")

      assert has_element?(lv, "#person_#{boss.id}", "Beth Boss")
      refute has_element?(lv, "#person_#{lead.id}")

      lv |> element("#person_#{boss.id} button[aria-expanded]") |> render_click()
      assert has_element?(lv, "#person_#{lead.id}", "Engineering · Lead")
      refute has_element?(lv, "#person_#{dev.id}")

      lv |> element("#person_#{lead.id} button[aria-expanded]") |> render_click()
      assert has_element?(lv, "#person_#{dev.id}", "Dana Dev")
    end

    test "searching opens the branch to the person", %{
      conn: conn,
      owner: owner,
      boss: boss,
      lead: lead,
      dev: dev
    } do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/reporting")

      lv |> element("#reporting_search") |> render_change(%{"q" => "dana"})
      assert_patch(lv, ~p"/w/dept-host/departments/reporting?q=dana")

      assert has_element?(lv, "#person_#{boss.id}")
      assert has_element?(lv, "#person_#{lead.id}")
      assert has_element?(lv, "#person_#{dev.id}")
    end

    test "says so when no one matches", %{conn: conn, owner: owner} do
      {:ok, _lv, html} =
        conn |> log_in_user(owner) |> live(~p"/w/dept-host/departments/reporting?q=zzzz")

      assert html =~ "No one matches"
    end
  end

  defp support_row(scope, department, user) do
    scope
    |> DepartmentMembers.list(department.id)
    |> Enum.find(&(&1.membership.user_id == user.id))
    |> Map.fetch!(:id)
  end
end
