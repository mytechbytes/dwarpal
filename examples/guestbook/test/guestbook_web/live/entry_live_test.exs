defmodule GuestbookWeb.EntryLiveTest do
  use GuestbookWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Dwarpal.TestHelpers
  alias Guestbook.Entries

  setup %{conn: conn} do
    user = TestHelpers.confirmed_user_fixture()
    %{conn: TestHelpers.log_in_user(conn, user), user: user}
  end

  test "signs the book and deletes the message", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/guestbook")

    assert lv |> form("#entry_form", entry: %{body: "Hello there"}) |> render_submit() =~
             "Hello there"

    [entry] = Entries.list_entries()
    refute lv |> element("#delete_#{entry.id}") |> render_click() =~ "Hello there"
  end

  test "only the author can delete", %{user: user} do
    {:ok, entry} = Entries.create_entry(%{user: user}, %{body: "Mine"})
    :ok = Entries.delete_entry(%{user: TestHelpers.confirmed_user_fixture()}, entry.id)
    assert [_] = Entries.list_entries()
  end

  test "needs sign-in" do
    assert {:error, {:redirect, _}} = live(build_conn(), ~p"/guestbook")
  end
end
