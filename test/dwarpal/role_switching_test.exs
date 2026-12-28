defmodule Dwarpal.RoleSwitchingTest do
  # async: false — switches the global config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Members, Scope, Workspaces}

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "switch"})
    person = confirmed_user_fixture()
    other = confirmed_user_fixture()
    membership_fixture(workspace, person, ["viewer", "admin"])
    membership_fixture(workspace, other, ["member"])
    %{owner: owner, workspace: workspace, person: person, other: other}
  end

  defp load(user, opts \\ []) do
    {:ok, scope} = Workspaces.load_scope(user, "switch", opts)
    scope
  end

  test "switched off, a person holds every role at once", %{person: person} do
    scope = load(person)

    assert scope.acting_role == nil
    assert Dwarpal.can?(scope, "members:manage")
    assert Members.switch_role(scope, "viewer") == {:error, :disabled}
  end

  describe "switched on" do
    setup do
      put_config(role_switching: true)
    end

    test "starts in the role with the most permissions", %{person: person} do
      scope = load(person)

      assert scope.acting_role == "admin"
      assert Scope.roles(scope) == ["admin"]
      assert Dwarpal.can?(scope, "members:manage")
    end

    test "only the chosen role applies, and it is remembered", %{person: person, other: other} do
      assert {:ok, _} = Members.switch_role(load(person), "viewer")

      scope = load(person)
      assert scope.acting_role == "viewer"
      refute Dwarpal.can?(scope, "members:manage")
      # Rules that read the saved roles again follow the chosen one too.
      assert Members.change_roles(scope, other.id, ["viewer"]) == {:error, :forbidden}
      assert Members.check_grant(scope, []) == {:error, :forbidden}
    end

    test "a role the person does not hold cannot be chosen", %{person: person} do
      assert Members.switch_role(load(person), "owner") == {:error, :forbidden}
    end

    test "with one role there is nothing to choose", %{other: other} do
      assert load(other).acting_role == nil
    end

    test "a token request holds every role", %{person: person} do
      {:ok, _} = Members.switch_role(load(person), "viewer")

      scope = load(person, all_roles: true)
      assert scope.acting_role == nil
      assert Dwarpal.can?(scope, "members:manage")
    end

    test "an owner acting as something else is not treated as owner",
         %{owner: owner, person: person} do
      {:ok, _} = Members.change_roles(load(owner), owner.id, ["owner", "viewer"])
      {:ok, _} = Members.switch_role(load(owner), "viewer")

      scope = load(owner)
      refute Scope.has_role?(scope, "owner")
      assert Members.transfer_ownership(scope, person.id) == {:error, :forbidden}
    end
  end
end
