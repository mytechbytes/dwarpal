defmodule TeamTasksWeb.TaskLiveTest do
  use TeamTasksWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Dwarpal.TestHelpers
  alias TeamTasks.Tasks

  setup do
    owner = TestHelpers.confirmed_user_fixture()
    workspace = TestHelpers.workspace_fixture(owner, %{slug: "acme-team"})

    %{
      owner: owner,
      workspace: workspace,
      scope: TestHelpers.workspace_scope(owner, workspace)
    }
  end

  defp sign_in(user), do: TestHelpers.log_in_user(build_conn(), user)

  test "adds, finishes and deletes a task", %{owner: owner, scope: scope} do
    {:ok, lv, _} = live(sign_in(owner), ~p"/w/acme-team/tasks")
    assert lv |> form("#task_form", task: %{title: "Ship it"}) |> render_submit() =~ "Ship it"

    [task] = Tasks.list_tasks(scope)
    assert lv |> element("#toggle_#{task.id}") |> render_click() =~ "Reopen"
    refute lv |> element("#delete_#{task.id}") |> render_click() =~ "Ship it"
  end

  test "a viewer can only read", %{workspace: workspace, scope: scope} do
    {:ok, task} = Tasks.create_task(scope, %{title: "Read me"})
    viewer = TestHelpers.confirmed_user_fixture()
    TestHelpers.membership_fixture(workspace, viewer, ["viewer"])

    {:ok, lv, html} = live(sign_in(viewer), ~p"/w/acme-team/tasks")
    assert html =~ "Read me"
    refute has_element?(lv, "#task_form")
    refute has_element?(lv, "#delete_#{task.id}")

    assert_raise Dwarpal.ForbiddenError, fn ->
      Tasks.delete_task(TestHelpers.workspace_scope(viewer, workspace), task.id)
    end
  end

  test "another workspace cannot see or delete it", %{scope: scope} do
    {:ok, task} = Tasks.create_task(scope, %{title: "Ours"})
    other = TestHelpers.confirmed_user_fixture()

    theirs =
      TestHelpers.workspace_scope(
        other,
        TestHelpers.workspace_fixture(other, %{slug: "other-team"})
      )

    assert Tasks.list_tasks(theirs) == []
    :ok = Tasks.delete_task(theirs, task.id)
    assert [_] = Tasks.list_tasks(scope)
  end
end
