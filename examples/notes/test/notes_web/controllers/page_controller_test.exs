defmodule NotesWeb.PageControllerTest do
  use NotesWeb.ConnCase

  test "GET /", %{conn: conn} do
    assert conn |> get(~p"/") |> html_response(200) =~ "Notes"
  end
end
