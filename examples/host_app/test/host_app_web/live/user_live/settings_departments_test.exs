defmodule HostAppWeb.UserLive.SettingsDepartmentsTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias HostApp.Departments
  alias HostApp.Departments.Members, as: DepartmentMembers
  alias HostApp.Departments.{Reporting, Roles}

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme Traders", slug: "profile-dept"})
    scope = workspace_scope(owner, workspace)

    boss = person(workspace, %{name: "Bea Boss"})
    lead = person(workspace, %{name: "Lee Lead"})
    ann = person(workspace, %{name: "Ann Archer"})
    peer = person(workspace, %{name: "Pat Peer"})

    {:ok, _} = Reporting.set_manager(scope, lead.id, boss.id)
    {:ok, _} = Reporting.set_manager(scope, peer.id, boss.id)
    {:ok, _} = Reporting.set_manager(scope, ann.id, lead.id)

    {:ok, eng} = Departments.create(scope, %{name: "Engineering"})
    {:ok, role} = Roles.create(scope, eng.id, %{name: "Tech Lead", max_members: 1})
    {:ok, _} = DepartmentMembers.add(scope, eng.id, lead.id, role.id)

    %{workspace: workspace, boss: boss, lead: lead, ann: ann, peer: peer}
  end

  defp person(workspace, attrs) do
    user = confirmed_user_fixture(attrs)
    membership_fixture(workspace, user, ["member"])
    user
  end

  test "shows the departments, the manager and the line through the person",
       %{conn: conn, workspace: workspace, lead: lead} do
    {:ok, lv, html} = conn |> log_in_user(lead) |> live(~p"/users/settings")

    section = "#your_place_#{workspace.id}"
    assert has_element?(lv, section, "Your place in Acme Traders")
    assert has_element?(lv, section, "Engineering")
    assert has_element?(lv, section, "Tech Lead")
    assert has_element?(lv, section, "Primary")
    assert has_element?(lv, section, "Bea Boss")

    line = "#reporting_line_#{workspace.id}"
    assert has_element?(lv, line, "Bea Boss")
    assert has_element?(lv, line, "Lee Lead")
    assert has_element?(lv, line, "Ann Archer")
    refute has_element?(lv, line, "Pat Peer")
    assert html =~ "You"
  end

  test "a manager sees their whole team below them and no manager above",
       %{conn: conn, workspace: workspace, boss: boss} do
    {:ok, lv, _} = conn |> log_in_user(boss) |> live(~p"/users/settings")

    line = "#reporting_line_#{workspace.id}"
    assert has_element?(lv, line, "Lee Lead")
    assert has_element?(lv, line, "Ann Archer")
    assert has_element?(lv, line, "Pat Peer")
    assert has_element?(lv, "#your_place_#{workspace.id}", "No manager")
  end

  test "someone with no department, manager or reports sees no such section",
       %{conn: conn, workspace: workspace} do
    loner = person(workspace, %{name: "Lo Ner"})

    {:ok, lv, _} = conn |> log_in_user(loner) |> live(~p"/users/settings")

    refute has_element?(lv, "#your_place_#{workspace.id}")
  end

  test "reads in Hindi when the person chose it", %{conn: conn, lead: lead} do
    {:ok, lead} = Dwarpal.Accounts.update_user_profile(lead, %{locale: "hi-IN"})

    {:ok, _lv, html} = conn |> log_in_user(lead) |> live(~p"/users/settings")

    assert html =~ "में आपका स्थान"
    refute html =~ "Your place in"
  end
end
