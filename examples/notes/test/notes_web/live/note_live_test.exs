defmodule NotesWeb.NoteLiveTest do
  use NotesWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Dwarpal.TestHelpers
  alias Notes.Notebook

  defp person do
    user = TestHelpers.confirmed_user_fixture()
    {:ok, workspace} = Dwarpal.Workspaces.ensure_personal_workspace(user)
    %{user: user, scope: TestHelpers.workspace_scope(user, workspace)}
  end

  setup %{conn: conn} do
    me = person()
    %{conn: TestHelpers.log_in_user(conn, me.user), scope: me.scope}
  end

  test "writes and deletes a note", %{conn: conn, scope: scope} do
    {:ok, lv, _} = live(conn, ~p"/notes")
    assert lv |> form("#note_form", note: %{body: "Buy milk"}) |> render_submit() =~ "Buy milk"

    [note] = Notebook.list_notes(scope)
    refute lv |> element("#delete_#{note.id}") |> render_click() =~ "Buy milk"
  end

  test "another person cannot see or delete it", %{scope: scope} do
    {:ok, note} = Notebook.create_note(scope, %{body: "Secret"})
    other = person().scope

    assert Notebook.list_notes(other) == []
    :ok = Notebook.delete_note(other, note.id)
    assert [_] = Notebook.list_notes(scope)
  end
end
