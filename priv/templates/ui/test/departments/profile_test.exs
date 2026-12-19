defmodule @@APP_MODULE@@.Departments.ProfileTest do
  use @@APP_MODULE@@.DataCase, async: true

  import Dwarpal.TestHelpers

  alias @@APP_MODULE@@.Departments
  alias @@APP_MODULE@@.Departments.{Members, Profile, Reporting, Roles}

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner)
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp person(workspace, name) do
    user = confirmed_user_fixture(%{name: name})
    membership_fixture(workspace, user, ["member"])
    user
  end

  defp reports_to(scope, user, manager),
    do: {:ok, _} = Reporting.set_manager(scope, user.id, manager.id)

  defp names(rows), do: Enum.map(rows, &{&1.kind, &1.depth, Profile.name(&1.person)})

  test "is nil for someone with no department, manager or reports", %{
    workspace: workspace,
    scope: scope
  } do
    loner = person(workspace, "Loner")
    assert Profile.for_user(scope, loner.id) == nil
  end

  test "is nil for someone who is not in the workspace", %{scope: scope} do
    stranger = confirmed_user_fixture()
    assert Profile.for_user(scope, stranger.id) == nil
  end

  test "shows the line through a person: everyone above, and everyone below, nobody beside",
       %{workspace: workspace, scope: scope} do
    boss = person(workspace, "Boss")
    lead = person(workspace, "Lead")
    ann = person(workspace, "Ann")
    ben = person(workspace, "Ben")
    intern = person(workspace, "Intern")
    peer = person(workspace, "Peer")

    reports_to(scope, lead, boss)
    reports_to(scope, peer, boss)
    reports_to(scope, ben, lead)
    reports_to(scope, ann, lead)
    reports_to(scope, intern, ann)

    profile = Profile.for_user(scope, lead.id)

    assert names(profile.outline) == [
             {:above, 0, "Boss"},
             {:you, 1, "Lead"},
             {:below, 2, "Ann"},
             {:below, 3, "Intern"},
             {:below, 2, "Ben"}
           ]

    assert Profile.name(profile.manager) == "Boss"
    assert profile.more == 0
  end

  test "the whole chain above is listed, top first", %{workspace: workspace, scope: scope} do
    [top, mid, low] = for n <- ["Top", "Mid", "Low"], do: person(workspace, n)
    reports_to(scope, mid, top)
    reports_to(scope, low, mid)

    profile = Profile.for_user(scope, low.id)

    assert names(profile.outline) == [{:above, 0, "Top"}, {:above, 1, "Mid"}, {:you, 2, "Low"}]
    assert Profile.name(profile.manager) == "Mid"
  end

  test "a manager with no manager sees their team", %{workspace: workspace, scope: scope} do
    boss = person(workspace, "Boss")
    ann = person(workspace, "Ann")
    reports_to(scope, ann, boss)

    profile = Profile.for_user(scope, boss.id)

    assert profile.manager == nil
    assert names(profile.outline) == [{:you, 0, "Boss"}, {:below, 1, "Ann"}]
  end

  test "lists the departments with the role in each, primary first", %{
    workspace: workspace,
    scope: scope
  } do
    ann = person(workspace, "Ann")
    {:ok, eng} = Departments.create(scope, %{name: "Engineering"})
    {:ok, support} = Departments.create(scope, %{name: "Support"})
    {:ok, qa} = Roles.create(scope, eng.id, %{name: "QA"})
    {:ok, agent} = Roles.create(scope, support.id, %{name: "Agent"})
    {:ok, _} = Members.add(scope, eng.id, ann.id, qa.id)
    {:ok, _} = Members.add(scope, support.id, ann.id, agent.id)

    profile = Profile.for_user(scope, ann.id)

    assert [%{is_primary: true} = first, second] = profile.departments
    assert first.department.name == "Engineering"
    assert first.role.name == "QA"
    assert second.department.name == "Support"
    assert [%{kind: :you}] = profile.outline
  end

  test "each person in the line carries their primary department", %{
    workspace: workspace,
    scope: scope
  } do
    boss = person(workspace, "Boss")
    ann = person(workspace, "Ann")
    reports_to(scope, ann, boss)
    {:ok, eng} = Departments.create(scope, %{name: "Engineering"})
    {:ok, dev} = Roles.create(scope, eng.id, %{name: "Developer"})
    {:ok, _} = Members.add(scope, eng.id, ann.id, dev.id)

    profile = Profile.for_user(scope, boss.id)

    assert [%{department: nil}, %{department: %{name: "Engineering"}}] = profile.outline
  end

  test "a long team is cut off and the rest is counted", %{workspace: workspace, scope: scope} do
    boss = person(workspace, "Boss")

    for n <- 1..105 do
      reports_to(scope, person(workspace, "P#{String.pad_leading("#{n}", 3, "0")}"), boss)
    end

    profile = Profile.for_user(scope, boss.id)

    assert length(profile.outline) == 101
    assert profile.more == 5
  end
end
