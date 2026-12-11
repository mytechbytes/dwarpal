defmodule Dwarpal.Workspaces.NotFoundError do
  @moduledoc """
  Raised when the workspace in the URL does not exist or the user is not a
  member of it. Phoenix turns it into a 404 page. The two cases look the same
  on purpose, so the page does not reveal which workspaces exist.
  """
  defexception message: "workspace not found", plug_status: 404
end
