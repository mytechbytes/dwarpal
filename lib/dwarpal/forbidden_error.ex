defmodule Dwarpal.ForbiddenError do
  @moduledoc """
  Raised by `Dwarpal.authorize!/2` and the permission guards when the user
  lacks a permission. Phoenix turns it into a 403 page.
  """
  defexception [:permission, plug_status: 403]

  @impl true
  def message(%{permission: nil}), do: "you do not have access to this"
  def message(%{permission: permission}), do: "you need the #{inspect(permission)} permission"
end
