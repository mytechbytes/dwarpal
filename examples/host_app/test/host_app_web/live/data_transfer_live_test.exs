defmodule HostAppWeb.DataTransferLiveTest do
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias Dwarpal.Audit.Event
  alias HostApp.Repo

  setup do
    Dwarpal.RateLimit.ETS.reset()
    owner = confirmed_user_fixture(%{name: "Olive Owner"})
    workspace = workspace_fixture(owner, %{name: "Acme", slug: "data-host"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp add(workspace, roles) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user, roles)
    user
  end

  @lists ~w(members invitations departments roles domains custom_domains apps api_keys webhooks audit)

  test "every list downloads in each format, and each download is audited", %{
    conn: conn,
    owner: owner
  } do
    conn = log_in_user(conn, owner)

    for list <- @lists, format <- Dwarpal.DataTransfer.formats(list) do
      response = get(conn, "/w/data-host/export/#{list}?format=#{format}&page=2")

      assert response.status == 200, "#{list}.#{format}"
      assert [disposition] = get_resp_header(response, "content-disposition")
      assert disposition =~ ".#{format}"
    end

    assert Repo.aggregate(Event, :count) >= length(@lists) * 3
  end

  test "a download follows the screen's search", %{conn: conn, owner: owner, workspace: workspace} do
    other = add(workspace, ["member"])

    body =
      conn
      |> log_in_user(owner)
      |> get("/w/data-host/export/members?format=csv&q=#{URI.encode_www_form(other.email)}")
      |> response(200)

    assert body =~ "email,name,roles"
    assert body =~ other.email
    refute body =~ owner.email
  end

  test "a department's people download, and its page offers both", %{
    conn: conn,
    owner: owner,
    scope: scope
  } do
    {:ok, department} = Dwarpal.Departments.create(scope, %{name: "Ops"})
    conn = log_in_user(conn, owner)

    assert conn
           |> get(
             "/w/data-host/export/department_members?format=csv&department_id=#{department.id}"
           )
           |> response(200) =~ "email,name,role"

    {:ok, lv, _} = live(conn, "/w/data-host/departments/#{department.id}")
    assert has_element?(lv, "#export_department_members")
    assert has_element?(lv, "#import_department_members_button")
  end

  test "without the permission there is no button and no download", %{
    conn: conn,
    workspace: workspace
  } do
    conn = log_in_user(conn, add(workspace, ["member"]))

    {:ok, lv, _} = live(conn, "/w/data-host/members")
    refute has_element?(lv, "#export_members")
    refute has_element?(lv, "#import_members_button")

    assert_error_sent 403, fn -> get(conn, "/w/data-host/export/members?format=csv") end

    assert_error_sent 403, fn ->
      get(conn, "/w/data-host/export/members?template=1&format=csv")
    end

    assert_error_sent 403, fn -> get(conn, "/w/data-host/audit/export.csv") end
  end

  test "an unknown list or format is not found", %{conn: conn, owner: owner} do
    conn = log_in_user(conn, owner)

    assert_error_sent 404, fn -> get(conn, "/w/data-host/export/nothing?format=csv") end
    assert_error_sent 404, fn -> get(conn, "/w/data-host/export/members?format=exe") end
    assert_error_sent 404, fn -> get(conn, "/w/data-host/export/apps?template=1") end
  end

  test "importing a file adds the rows and reports the bad ones", %{conn: conn, owner: owner} do
    conn = log_in_user(conn, owner)

    assert conn
           |> get("/w/data-host/export/departments?template=1&format=csv")
           |> response(200) =~ "name,code,parent"

    {:ok, lv, _} = live(conn, "/w/data-host/departments")
    lv |> element("#import_departments_button") |> render_click()

    file =
      file_input(lv, "#import_departments_form", :file, [
        %{name: "departments.csv", content: "name,code,parent\nSales,S,\nLost,,Nowhere\n"}
      ])

    render_upload(file, "departments.csv")
    lv |> form("#import_departments_form") |> render_submit()

    assert has_element?(lv, "#import_departments_report", "1 row added.")
    assert has_element?(lv, "#import_departments_report", "Line 3: Lost")
    assert has_element?(lv, "#departments", "Sales")
  end

  test "the platform's lists download for platform staff only", %{conn: conn, owner: owner} do
    conn = log_in_user(conn, owner)
    assert_error_sent 403, fn -> get(conn, "/admin/export/users?format=csv") end

    {:ok, _} = Dwarpal.Platform.grant(owner, "platform_admin")

    for {list, name} <- [
          {"users", "platform_users"},
          {"workspaces", "platform_workspaces"},
          {"roles", "platform_roles"},
          {"audit", "platform_audit"}
        ],
        format <- Dwarpal.DataTransfer.formats(name) do
      assert conn |> get("/admin/export/#{list}?format=#{format}") |> response(200)
    end

    {:ok, lv, _} = live(conn, "/admin/users")
    assert has_element?(lv, "#export_platform_users_xlsx")
  end
end
