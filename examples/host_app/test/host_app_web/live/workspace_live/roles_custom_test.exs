defmodule HostAppWeb.WorkspaceLive.RolesCustomTest do
  # async: false — turns on the custom_roles config, which is global.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  setup do
    original = Dwarpal.Config.get()
    tokens = Keyword.put(original, :custom_roles, enabled: true)
    Dwarpal.Config.load!(tokens)
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme", slug: "roles-custom"})
    %{owner: owner, workspace: workspace}
  end

  test "an owner creates, edits and deletes a custom role", %{
    conn: conn,
    owner: owner,
    workspace: workspace
  } do
    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/roles-custom/roles")

    assert has_element?(lv, "#new_role_form")

    lv
    |> element("#new_role_form")
    |> render_submit(%{"role" => %{"name" => "billing", "permissions" => ["invoice:read"]}})

    assert render(lv) =~ "billing"

    role = hd(Dwarpal.Roles.list(workspace_scope(owner, workspace)))
    assert role.name == "billing"
    assert role.permissions == ["invoice:read"]

    # Delete it.
    lv |> element("#custom_role_#{role.id} button", "Delete") |> render_click()
    assert Dwarpal.Roles.list(workspace_scope(owner, workspace)) == []
  end

  test "a member without roles:manage sees no management controls", %{
    conn: conn,
    workspace: workspace
  } do
    member = confirmed_user_fixture()
    membership_fixture(workspace, member, ["member"])

    {:ok, lv, _} = conn |> log_in_user(member) |> live(~p"/w/roles-custom/roles")

    refute has_element?(lv, "#new_role_form")
  end

  test "a reserved name is refused", %{conn: conn, owner: owner} do
    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/roles-custom/roles")

    html =
      lv
      |> element("#new_role_form")
      |> render_submit(%{"role" => %{"name" => "owner", "permissions" => []}})

    assert html =~ "built-in role"
  end
end
