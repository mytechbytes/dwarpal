defmodule Dwarpal.Workspaces.PlugsTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers
  import Plug.Conn

  alias Dwarpal.{Scope, Workspaces}
  alias Dwarpal.Workspaces.{NotFoundError, Plugs}

  defp conn_for(path, user, method \\ :get) do
    slug = path |> String.split("?") |> hd() |> String.split("/") |> Enum.at(2)

    method
    |> Plug.Test.conn(path)
    |> Map.put(:secret_key_base, String.duplicate("s", 64))
    |> Plug.Test.init_test_session(%{})
    |> Phoenix.Controller.fetch_flash([])
    |> Map.put(:path_params, %{"slug" => slug})
    |> assign(:current_scope, Scope.for_user(user))
  end

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "plug-co"})
    %{owner: owner, workspace: workspace}
  end

  test "assigns the workspace scope for a member", %{owner: owner, workspace: workspace} do
    conn = Plugs.fetch_current_workspace(conn_for("/w/plug-co/invoices", owner), [])

    refute conn.halted
    scope = conn.assigns.current_scope
    assert scope.workspace.id == workspace.id
    assert scope.membership.roles == ["owner"]
    assert scope.permissions == :all
  end

  test "records the workspace as the last used one", %{owner: owner, workspace: workspace} do
    conn = Plugs.fetch_current_workspace(conn_for("/w/plug-co", owner), [])

    assert conn.assigns.current_scope.user.last_workspace_id == workspace.id
    assert Dwarpal.Accounts.get_user!(owner.id).last_workspace_id == workspace.id
  end

  test "a non-member gets a 404, the same as for a missing workspace", %{workspace: workspace} do
    outsider = confirmed_user_fixture()

    for slug <- [workspace.slug, "no-such-co"] do
      assert_raise NotFoundError, fn ->
        Plugs.fetch_current_workspace(conn_for("/w/#{slug}", outsider), [])
      end
    end

    assert Plug.Exception.status(%NotFoundError{}) == 404
  end

  test "a request with no slug is a 404", %{owner: owner} do
    conn = %{conn_for("/w/x", owner) | path_params: %{}}
    assert_raise NotFoundError, fn -> Plugs.fetch_current_workspace(conn, []) end
  end

  test "an old slug redirects, keeping the path and query", %{owner: owner, workspace: workspace} do
    {:ok, _} = Workspaces.update_workspace(workspace_scope(owner, workspace), %{slug: "plug-new"})

    conn = Plugs.fetch_current_workspace(conn_for("/w/plug-co/invoices/7?page=2", owner), [])

    assert conn.halted
    assert conn.status == 301
    assert get_resp_header(conn, "location") == ["/w/plug-new/invoices/7?page=2"]
  end

  test "an old slug redirects without a query string", %{owner: owner, workspace: workspace} do
    {:ok, _} = Workspaces.update_workspace(workspace_scope(owner, workspace), %{slug: "plug-new"})

    conn = Plugs.fetch_current_workspace(conn_for("/w/plug-co", owner), [])
    assert get_resp_header(conn, "location") == ["/w/plug-new"]
  end

  test "an old slug on a POST redirects with 308 so the method is kept", %{
    owner: owner,
    workspace: workspace
  } do
    {:ok, _} = Workspaces.update_workspace(workspace_scope(owner, workspace), %{slug: "plug-new"})

    conn = Plugs.fetch_current_workspace(conn_for("/w/plug-co/items", owner, :post), [])
    assert conn.status == 308
  end

  test "a visitor is sent to sign in" do
    conn = Plugs.fetch_current_workspace(conn_for("/w/plug-co", nil), [])

    assert conn.halted
    assert get_resp_header(conn, "location") == ["/users/log-in"]
  end

  describe "require_permission/2" do
    setup %{workspace: workspace} do
      admin = confirmed_user_fixture()
      membership_fixture(workspace, admin, ["admin"])
      viewer = confirmed_user_fixture()
      membership_fixture(workspace, viewer, ["viewer"])
      %{admin: admin, viewer: viewer}
    end

    defp in_workspace(user), do: Plugs.fetch_current_workspace(conn_for("/w/plug-co", user), [])

    test "lets through a user who holds the permission", %{admin: admin} do
      conn = admin |> in_workspace() |> Plugs.require_permission("settings:edit")
      refute conn.halted
    end

    test "gives a 403 to one who does not", %{viewer: viewer} do
      conn = in_workspace(viewer)

      error =
        assert_raise Dwarpal.ForbiddenError, fn ->
          Plugs.require_permission(conn, "settings:edit")
        end

      assert error.permission == "settings:edit"
      assert Plug.Exception.status(error) == 403
    end

    test "an owner passes everything", %{owner: owner} do
      conn = owner |> in_workspace() |> Plugs.require_permission("anything:at_all")
      refute conn.halted
    end

    test "a visitor is sent to sign in" do
      conn = Plugs.require_permission(conn_for("/w/plug-co", nil), "settings:edit")
      assert conn.halted
      assert get_resp_header(conn, "location") == ["/users/log-in"]
    end

    test "outside a workspace nothing is permitted", %{owner: owner} do
      conn = conn_for("/w/plug-co", owner)

      assert_raise Dwarpal.ForbiddenError, fn ->
        Plugs.require_permission(conn, "settings:edit")
      end
    end
  end

  describe "require_platform_permission/2" do
    test "needs a platform role, not a workspace role", %{owner: owner} do
      conn = in_workspace(owner)

      assert_raise Dwarpal.ForbiddenError, fn ->
        Plugs.require_platform_permission(conn, "platform_users:read")
      end

      {:ok, support} = Dwarpal.Platform.grant(confirmed_user_fixture(), "support")
      conn = Plugs.require_platform_permission(conn_for("/w/x", support), "platform_users:read")
      refute conn.halted
    end

    test "a visitor is sent to sign in" do
      conn = Plugs.require_platform_permission(conn_for("/w/x", nil), "platform_users:read")
      assert conn.halted
    end
  end

  describe "require_platform_two_factor/2" do
    test "lets through anyone whom no rule asks for two-factor", %{owner: owner} do
      for user <- [owner, nil] do
        refute Plugs.require_platform_two_factor(conn_for("/w/x", user)).halted
      end
    end
  end
end
