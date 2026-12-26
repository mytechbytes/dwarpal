defmodule GuestbookWeb.PageControllerTest do
  use GuestbookWeb.ConnCase

  test "GET /", %{conn: conn} do
    assert conn |> get(~p"/") |> html_response(200) =~ "Guestbook"
  end
end
