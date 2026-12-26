defmodule GuestbookWeb.PageController do
  use GuestbookWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
