defmodule Dwarpal.TestHelpers do
  @moduledoc """
  Helpers for testing code built on Dwarpal (HI-05).

  Only scope building exists so far. Building users, workspaces and
  memberships, and signing in as a role, arrive with the phases that
  introduce those schemas.
  """

  alias Dwarpal.Scope

  @doc """
  Builds a `Dwarpal.Scope` for tests.

      scope = Dwarpal.TestHelpers.build_scope(permissions: ["invoice:create"])
  """
  @spec build_scope(Enumerable.t()) :: Scope.t()
  def build_scope(attrs \\ []), do: Scope.new(attrs)
end
