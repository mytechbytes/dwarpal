defmodule HostAppWeb.WorkspaceLive.RoleSwitchTest do
  # async: false — switches role switching on for the whole app.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  setup %{conn: conn} do
    original = Dwarpal.Config.get()
    Dwarpal.Config.load!(Keyword.put(original, :role_switching, true))
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    workspace = workspace_fixture(confirmed_user_fixture(), %{slug: "switch-host"})
    person = confirmed_user_fixture()
    membership_fixture(workspace, person, ["admin", "viewer"])
    %{conn: log_in_user(conn, person)}
  end

  test "the top bar switches the role that applies", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/w/switch-host/members")
    assert has_element?(lv, "#role_switcher_button", "admin")
    assert has_element?(lv, "#switch_role_viewer")

    conn = post(conn, ~p"/w/switch-host/role?role=viewer")
    assert redirected_to(conn) == ~p"/w/switch-host"

    {:ok, lv, _} = live(conn, ~p"/w/switch-host/members")
    assert has_element?(lv, "#role_switcher_button", "viewer")
    refute has_element?(lv, "button", "Change roles")
  end

  test "a role the person does not hold is refused", %{conn: conn} do
    conn = post(conn, ~p"/w/switch-host/role?role=owner")

    assert Phoenix.Flash.get(conn.assigns.flash, :error) == "You cannot do that."
  end
end
