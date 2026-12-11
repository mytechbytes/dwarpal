defmodule Dwarpal.TestHelpersTest do
  use ExUnit.Case, async: true

  alias Dwarpal.{Scope, TestHelpers}

  test "build_scope/1 builds a scope" do
    scope = TestHelpers.build_scope(user: :u, permissions: ["invoice:create"])

    assert %Scope{user: :u} = scope
    assert Scope.permitted?(scope, "invoice:create")
  end

  test "build_scope/0 builds an anonymous scope" do
    refute Scope.signed_in?(TestHelpers.build_scope())
  end
end
