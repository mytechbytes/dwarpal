defmodule Dwarpal.TenancyError do
  @moduledoc """
  Raised when code asks for workspaces in an app set up without them
  (`config :dwarpal, tenancy: :none`). The workspace tables are not there, so
  failing early with this message is kinder than a database error.
  """
  defexception message:
                 "workspaces are not available because config :dwarpal, tenancy is :none. " <>
                   "Set tenancy: :workspaces (or :personal) and run " <>
                   "`mix dwarpal.install --tenancy workspaces` to add them."
end
