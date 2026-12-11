defmodule HostAppWeb.PersonalController do
  @moduledoc """
  Shows that a page can run inside a user's personal workspace with no slug in
  its address. Sample only: it is not copied by `mix dwarpal.gen.ui`.
  """
  use HostAppWeb, :controller

  def show(conn, _params) do
    %{workspace: workspace, user: user} = conn.assigns.current_scope
    text(conn, "#{user.email} is in #{workspace.name} (#{workspace.slug})")
  end
end
