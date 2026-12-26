defmodule TeamTasksWeb.PageController do
  use TeamTasksWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
