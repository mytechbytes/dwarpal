defmodule HostAppWeb.PageController do
  use HostAppWeb, :controller

  alias Dwarpal.Workspaces

  # Signed-in users go to the workspace they used last, or to the picker.
  def home(%{assigns: %{current_scope: %{user: %{} = user}}} = conn, _params) do
    redirect(conn, to: Workspaces.landing_path(user) || ~p"/workspaces")
  end

  def home(conn, _params) do
    render(conn, :home)
  end
end
