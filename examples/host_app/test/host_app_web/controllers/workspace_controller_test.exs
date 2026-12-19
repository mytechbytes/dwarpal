defmodule HostAppWeb.WorkspaceControllerTest do
  # async: false — toggles the workspace.export_enabled config, which is global.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  defp enable_export do
    original = Dwarpal.Config.get()
    workspace = Keyword.put(original[:workspace], :export_enabled, true)
    Dwarpal.Config.load!(Keyword.put(original, :workspace, workspace))
    on_exit(fn -> Dwarpal.Config.load!(original) end)
  end

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme", slug: "ws-export"})
    %{owner: owner, workspace: workspace}
  end

  describe "GET /w/:slug/settings/export" do
    test "an owner downloads the workspace data as JSON", %{conn: conn, owner: owner} do
      enable_export()

      conn = conn |> log_in_user(owner) |> get(~p"/w/ws-export/settings/export")

      assert response_content_type(conn, :json)
      [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ~s(filename="workspace-ws-export-data.json")

      data = Jason.decode!(response(conn, 200))
      assert data["workspace"]["slug"] == "ws-export"
    end

    test "a non-owner is redirected, not given the data", %{conn: conn, workspace: workspace} do
      enable_export()
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["member"])

      conn = conn |> log_in_user(member) |> get(~p"/w/ws-export/settings/export")

      assert redirected_to(conn) =~ "/settings"
    end

    test "it redirects when the feature is off", %{conn: conn, owner: owner} do
      conn = conn |> log_in_user(owner) |> get(~p"/w/ws-export/settings/export")
      assert redirected_to(conn) =~ "/settings"
    end
  end

  describe "the settings screen button" do
    test "an owner sees the download button when the feature is on", %{conn: conn, owner: owner} do
      enable_export()
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/ws-export/settings/data")
      assert has_element?(lv, "#export_workspace")
    end

    test "the button is hidden when the feature is off", %{conn: conn, owner: owner} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/ws-export/settings/data")
      refute has_element?(lv, "#export_workspace")
    end

    test "a non-owner who can open settings still does not see the button", %{
      conn: conn,
      workspace: workspace
    } do
      enable_export()
      # An admin can open the settings screen (settings:edit) but is not the
      # owner, so the owner-only export button stays hidden.
      admin = confirmed_user_fixture()
      membership_fixture(workspace, admin, ["admin"])

      {:ok, lv, _} = conn |> log_in_user(admin) |> live(~p"/w/ws-export/settings/data")
      refute has_element?(lv, "#export_workspace")
    end
  end
end
