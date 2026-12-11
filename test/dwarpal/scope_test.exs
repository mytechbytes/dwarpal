defmodule Dwarpal.ScopeTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Scope

  test "an empty scope is anonymous and outside any workspace" do
    scope = Scope.new()

    refute Scope.signed_in?(scope)
    refute Scope.in_workspace?(scope)
    assert scope.permissions == MapSet.new()
  end

  test "new/1 accepts a keyword list or a map" do
    assert %Scope{user: :u} = Scope.new(user: :u)
    assert %Scope{user: :u} = Scope.new(%{user: :u})
  end

  test "holds user, workspace and membership" do
    scope = Scope.new(user: :u, workspace: :w, membership: :m)

    assert Scope.signed_in?(scope)
    assert Scope.in_workspace?(scope)
    assert {scope.user, scope.workspace, scope.membership} == {:u, :w, :m}
  end

  test "permitted?/2 checks the in-memory permission set" do
    scope = Scope.new(permissions: ["invoice:create", "invoice:read", "invoice:read"])

    assert MapSet.size(scope.permissions) == 2
    assert Scope.permitted?(scope, "invoice:create")
    refute Scope.permitted?(scope, "invoice:delete")
  end

  test "for_user/1 builds the scope for a user, or an anonymous one" do
    assert %Scope{user: :u} = Scope.for_user(:u)
    refute Scope.signed_in?(Scope.for_user(nil))
  end
end
