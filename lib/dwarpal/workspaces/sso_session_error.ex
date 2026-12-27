defmodule Dwarpal.Workspaces.SsoSessionError do
  @moduledoc """
  Raised when a session signed in through one workspace's single sign-on asks
  for another workspace. Phoenix turns it into a 403 page. Signing out and in
  again the normal way opens it.
  """
  defexception message:
                 "you signed in with another workspace's single sign-on. " <>
                   "Sign out and sign in without it to open this workspace",
               plug_status: 403
end
