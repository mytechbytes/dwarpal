defmodule Dwarpal.Workspaces.SuspendedError do
  @moduledoc """
  Raised when the workspace in the URL is suspended (WS-10). Phoenix turns it
  into a 403 page. Unlike a soft-deleted workspace, a suspended one is not
  hidden: members are told it is suspended rather than shown a 404.
  """
  defexception message: "this workspace is suspended", plug_status: 403
end
