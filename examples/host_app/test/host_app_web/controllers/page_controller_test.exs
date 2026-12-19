defmodule HostAppWeb.PageControllerTest do
  use HostAppWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Welcome to HostApp"
  end
end
