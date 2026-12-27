defmodule HostAppWeb.UserLive.NotificationsTest do
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.Notifications

  setup :register_and_log_in_user

  defp notify(user, title, attrs \\ %{}) do
    {:ok, [note]} =
      Notifications.notify(user, :announcement, Map.merge(%{title: title}, attrs))

    note
  end

  test "lists them, marks one read and then all", %{conn: conn, user: user} do
    first = notify(user, "First thing", %{body: "Details"})
    notify(user, "Second thing")

    {:ok, lv, _} = live(conn, ~p"/users/notifications")
    assert has_element?(lv, "#notifications", "First thing")
    assert has_element?(lv, "#notification_count", "2")

    lv |> element("#read_#{first.id}") |> render_click()
    assert has_element?(lv, "#notification_count", "1")

    lv |> element("#mark_all_read") |> render_click()
    refute has_element?(lv, "#notification_count")
    refute has_element?(lv, "#mark_all_read")
  end

  test "pages through both inboxes", %{conn: conn, user: user} do
    workspace = Dwarpal.TestHelpers.workspace_fixture(user, %{slug: "busy-co"})
    for n <- 1..21, do: notify(user, "Note #{n}", %{workspace: workspace})

    for path <- [~p"/users/notifications", ~p"/w/busy-co/notifications"] do
      {:ok, lv, _} = live(conn, path)
      lv |> element(~s(nav a[aria-label="Page 2"])) |> render_click()

      assert_patched(lv, "#{path}?page=2")
    end
  end

  test "opening one marks it read and goes there", %{conn: conn, user: user} do
    note = notify(user, "Look", %{path: "/users/settings"})
    {:ok, lv, _} = live(conn, ~p"/users/notifications")

    assert {:error, {:redirect, %{to: "/users/settings"}}} =
             lv |> element("#open_#{note.id}") |> render_click()

    assert Notifications.unread_count(user) == 0
  end

  test "a workspace's inbox holds only its own", %{conn: conn, user: user} do
    workspace = Dwarpal.TestHelpers.workspace_fixture(user, %{slug: "inbox-co"})
    notify(user, "From the workspace", %{workspace: workspace})
    notify(user, "From elsewhere")

    {:ok, lv, _} = live(conn, ~p"/w/inbox-co/notifications")
    assert has_element?(lv, "#notifications", "From the workspace")
    refute has_element?(lv, "#notifications", "From elsewhere")

    lv |> element("#mark_all_read") |> render_click()
    assert Notifications.unread_count(user) == 1
  end

  test "an open page shows a new one as it arrives", %{conn: conn, user: user} do
    {:ok, inbox, _} = live(conn, ~p"/users/notifications")
    {:ok, other, _} = live(conn, ~p"/users/sessions")

    notify(user, "Just now")

    assert render(inbox) =~ "Just now"
    assert has_element?(other, "#notification_count", "1")
  end

  test "email preferences are saved, and required ones are fixed", %{conn: conn, user: user} do
    {:ok, lv, _} = live(conn, ~p"/users/settings/notifications")
    assert has_element?(lv, "#email_account[disabled]")

    lv
    |> form("#notification_preferences")
    |> render_change(%{"email" => %{"announcement" => "false"}})

    refute Notifications.email?(user, :announcement)
    refute has_element?(lv, "#email_announcement[checked]")
  end
end
