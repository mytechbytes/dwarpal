defmodule HostAppWeb.PageController do
  use HostAppWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
