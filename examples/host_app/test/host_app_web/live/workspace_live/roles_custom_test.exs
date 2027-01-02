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

  test "an owner creates, edits and deletes a custom role on their own pages", %{
    conn: conn,
    owner: owner,
    workspace: workspace
  } do
    conn = log_in_user(conn, owner)
    {:ok, lv, _} = live(conn, ~p"/w/roles-custom/roles")

    {:ok, form, _} = lv |> element("#new_role_link") |> render_click() |> follow_redirect(conn)
    assert has_element?(form, "#role_form")

    {:ok, lv, html} =
      form
      |> element("#role_form")
      |> render_submit(%{"role" => %{"name" => "billing", "permissions" => ["invoice:read"]}})
      |> follow_redirect(conn, ~p"/w/roles-custom/roles")

    assert html =~ "Role created."
    assert has_element?(lv, "#roles", "billing")

    role = hd(Dwarpal.Roles.list(workspace_scope(owner, workspace)))
    assert role.permissions == ["invoice:read"]

    # Edit it: the name stays, the permissions change.
    {:ok, edit, _} = live(conn, ~p"/w/roles-custom/roles/#{role.id}/edit")

    {:ok, lv, _} =
      edit
      |> element("#role_form")
      |> render_submit(%{"role" => %{"permissions" => ["invoice:read", "invoice:write"]}})
      |> follow_redirect(conn, ~p"/w/roles-custom/roles")

    assert hd(Dwarpal.Roles.list(workspace_scope(owner, workspace))).permissions ==
             ["invoice:read", "invoice:write"]

    # Delete it.
    lv |> element("#role_actions_#{role.id} button", "Delete") |> render_click()
    assert Dwarpal.Roles.list(workspace_scope(owner, workspace)) == []
  end

  test "filters by type and by permission, with chips", %{
    conn: conn,
    owner: owner,
    workspace: workspace
  } do
    scope = workspace_scope(owner, workspace)

    {:ok, _} =
      Dwarpal.Roles.create(scope, %{"name" => "billing", "permissions" => ["invoice:read"]})

    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/roles-custom/roles?type[]=custom")

    assert has_element?(lv, "#roles", "billing")
    refute has_element?(lv, "#role_owner")
    assert has_element?(lv, "#applied_filters", "Custom")

    lv
    |> element(~s(#applied_filters button[aria-label="Remove all Type filters"]))
    |> render_click()

    assert_patch(lv, ~p"/w/roles-custom/roles")
    assert has_element?(lv, "#role_owner")

    lv |> element("#role_search") |> render_change(%{"q" => "bill"})
    assert_patch(lv, ~p"/w/roles-custom/roles?q=bill")
    assert has_element?(lv, "#roles", "billing")
    refute has_element?(lv, "#role_member")
  end

  test "a member without roles:manage sees no management controls", %{
    conn: conn,
    workspace: workspace
  } do
    member = confirmed_user_fixture()
    membership_fixture(workspace, member, ["member"])
    conn = log_in_user(conn, member)

    {:ok, lv, _} = live(conn, ~p"/w/roles-custom/roles")
    refute has_element?(lv, "#new_role_link")

    # The pages themselves are closed to them.
    assert_raise Dwarpal.ForbiddenError, fn -> live(conn, ~p"/w/roles-custom/roles/new") end
  end

  test "a reserved name is refused and the form stays", %{conn: conn, owner: owner} do
    {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/roles-custom/roles/new")

    html =
      lv
      |> element("#role_form")
      |> render_submit(%{"role" => %{"name" => "owner", "permissions" => []}})

    assert html =~ "built-in role"
    assert has_element?(lv, "#role_form")
  end

  describe "a page open while a custom role changes" do
    setup %{owner: owner, workspace: workspace} do
      scope = workspace_scope(owner, workspace)

      {:ok, role} =
        Dwarpal.Roles.create(scope, %{"name" => "billing", "permissions" => ["invoice:read"]})

      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["billing"])

      %{scope: scope, role: role, member: member}
    end

    test "loses access when the role loses the permission", %{
      conn: conn,
      scope: scope,
      role: role,
      member: member
    } do
      {:ok, lv, _} = conn |> log_in_user(member) |> live(~p"/w/roles-custom/invoices")

      {:ok, _} = Dwarpal.Roles.update(scope, role.id, %{"permissions" => []})

      flash = assert_redirect(lv, "/w/roles-custom")
      assert flash["error"] =~ "no longer have access"
    end

    test "loses access when the role is deleted", %{
      conn: conn,
      scope: scope,
      role: role,
      member: member
    } do
      {:ok, lv, _} = conn |> log_in_user(member) |> live(~p"/w/roles-custom/invoices")

      {:ok, _} = Dwarpal.Roles.delete(scope, role.id)

      flash = assert_redirect(lv, "/w/roles-custom")
      assert flash["error"] =~ "no longer have access"
    end

    test "stays open when the role keeps the permission", %{
      conn: conn,
      scope: scope,
      role: role,
      member: member
    } do
      {:ok, lv, _} = conn |> log_in_user(member) |> live(~p"/w/roles-custom/invoices")

      {:ok, _} =
        Dwarpal.Roles.update(scope, role.id, %{
          "permissions" => ["invoice:read", "invoice:write"]
        })

      assert render(lv)
    end
  end
end
