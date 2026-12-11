defmodule Dwarpal.MissingScopeError do
  @moduledoc """
  Raised when a tenant query or transaction is built without a workspace in
  the scope, or a per-user query (`Dwarpal.Query.owned/3`) without a user. It
  is always an app bug: a query for tenant data must know which workspace it is
  for (WS-11).
  """
  defexception message:
                 "this needs a scope with a workspace; " <>
                   "load it with Dwarpal.Workspaces.load_scope/2 or the :require_workspace hook"
end
