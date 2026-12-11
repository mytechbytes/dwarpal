defmodule Dwarpal.TenancyTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Tenancy

  test "has three modes and defaults to workspaces" do
    assert Tenancy.modes() == [:none, :personal, :workspaces]
    assert Tenancy.default() == :workspaces
  end

  test "only :none has no workspaces" do
    refute Tenancy.workspaces?(:none)
    assert Tenancy.workspaces?(:personal)
    assert Tenancy.workspaces?(:workspaces)
  end

  test "only workspaces has Dwarpal's own workspace screens" do
    assert Tenancy.workspace_screens?(:workspaces)
    refute Tenancy.workspace_screens?(:personal)
    refute Tenancy.workspace_screens?(:none)
  end

  test "parse!/1 reads command-line values and atoms" do
    assert Tenancy.parse!("none") == :none
    assert Tenancy.parse!("personal") == :personal
    assert Tenancy.parse!(:workspaces) == :workspaces
  end

  test "parse!/1 names the choices when the mode is unknown" do
    assert_raise ArgumentError, ~r/unknown tenancy "teams". Use none, personal, workspaces/, fn ->
      Tenancy.parse!("teams")
    end

    assert_raise ArgumentError, ~r/unknown tenancy 1/, fn -> Tenancy.parse!(1) end
  end
end
