defmodule HostAppWeb.WorkspaceLive.DedicatedTest do
  # async: false — flips the global dedicated-instance config.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  setup %{conn: conn} do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "only-tenant", name: "Only Tenant"})

    original = Dwarpal.Config.get()
    workspace_cfg = Keyword.merge(original[:workspace] || [], dedicated: "only-tenant")
    Dwarpal.Config.load!(Keyword.put(original, :workspace, workspace_cfg))
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    %{conn: log_in_user(conn, owner), workspace: workspace}
  end

  test "the workspace list redirects into the one workspace", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/w/only-tenant"}}} = live(conn, ~p"/workspaces")
  end

  test "creating a workspace is off and redirects", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/w/only-tenant"}}} = live(conn, ~p"/workspaces/new")
  end

  test "the workspace switcher link is hidden", %{conn: conn} do
    {:ok, _lv, html} = live(conn, ~p"/w/only-tenant")
    refute html =~ ~s(href="/workspaces")
  end
end
