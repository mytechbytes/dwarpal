defmodule Dwarpal.PermissionsTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Permissions

  test "a role set to :all has every permission" do
    assert Permissions.for_roles(["owner"]) == :all
    assert Permissions.for_roles(["member", "owner"]) == :all
  end

  test "a role has the permissions listed for it in config" do
    assert Permissions.for_roles(["admin"]) ==
             MapSet.new(["members:manage", "apps:manage", "settings:edit"])
  end

  test "several roles give the union of their permissions" do
    assert Permissions.for_roles(["admin", "viewer", "manager"]) ==
             MapSet.new(["members:manage", "apps:manage", "settings:edit"])
  end

  test "roles with no permissions, unknown roles and no roles grant nothing" do
    assert Permissions.for_roles(["viewer"]) == MapSet.new()
    assert Permissions.for_roles(["deleted-role"]) == MapSet.new()
    assert Permissions.for_roles([]) == MapSet.new()
  end

  test "role_names/0 lists the configured roles" do
    assert Permissions.role_names() == ["owner", "admin", "manager", "member", "viewer"]
  end
end
