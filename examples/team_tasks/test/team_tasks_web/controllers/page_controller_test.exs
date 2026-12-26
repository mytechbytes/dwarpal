defmodule TeamTasksWeb.PageControllerTest do
  use TeamTasksWeb.ConnCase

  test "GET /", %{conn: conn} do
    assert conn |> get(~p"/") |> html_response(200) =~ "Team Tasks"
  end
end
