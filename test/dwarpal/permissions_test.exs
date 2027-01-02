defmodule Dwarpal.PermissionsTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Permissions

  test "a role set to :all has every permission" do
    assert Permissions.for_roles(["owner"]) == :all
    assert Permissions.for_roles(["member", "owner"]) == :all
  end

  test "a role has the permissions listed for it in config" do
    assert Permissions.for_roles(["admin"]) ==
             MapSet.new(
               [
                 "api_keys:manage",
                 "members:manage",
                 "apps:manage",
                 "settings:edit",
                 "roles:manage",
                 "webhooks:manage"
               ] ++ Dwarpal.DataTransfer.permissions()
             )
  end

  test "several roles give the union of their permissions" do
    assert Permissions.for_roles(["admin", "viewer", "manager"]) ==
             MapSet.new(
               [
                 "api_keys:manage",
                 "members:manage",
                 "apps:manage",
                 "settings:edit",
                 "roles:manage",
                 "webhooks:manage"
               ] ++ Dwarpal.DataTransfer.permissions()
             )
  end

  test "custom roles merge in and config role names still win" do
    custom = %{"billing" => ["invoice:pay"]}

    assert Permissions.for_roles(["billing"], custom) == MapSet.new(["invoice:pay"])

    assert Permissions.for_roles(["viewer", "billing"], custom) ==
             MapSet.new(["invoice:pay"])
  end

  test "roles with no permissions, unknown roles and no roles grant nothing" do
    assert Permissions.for_roles(["viewer"]) == MapSet.new()
    assert Permissions.for_roles(["deleted-role"]) == MapSet.new()
    assert Permissions.for_roles([]) == MapSet.new()
  end

  test "role_names/0 lists the configured roles" do
    assert Permissions.role_names() == ["owner", "admin", "manager", "member", "viewer"]
  end

  test "catalog/0 lists every permission named in config roles, plus Dwarpal's own" do
    catalog = Permissions.catalog()

    assert "members:manage" in catalog
    assert "roles:manage" in catalog
    assert "settings:edit" in catalog
    assert catalog == Enum.sort(catalog)
    assert catalog == Enum.uniq(catalog)
  end

  test "describe/1 lists config roles, then custom roles, flagged" do
    rows = Permissions.describe(%{"billing" => ["invoice:pay"]})

    assert %{name: "owner", permissions: :all, custom: false} in rows
    assert %{name: "billing", permissions: ["invoice:pay"], custom: true} in rows
  end

  test "platform roles resolve the same way" do
    assert Permissions.for_platform_roles(["platform_admin"]) == :all

    assert Permissions.for_platform_roles(["support"]) ==
             MapSet.new([
               "platform_workspaces:read",
               "platform_users:read",
               "platform_users:impersonate"
             ])

    assert Permissions.for_platform_roles(["nope"]) == MapSet.new()
    assert Permissions.platform_role_names() == ["platform_admin", "support"]
  end

  test "subset?/2 compares what two sets of permissions allow" do
    a = MapSet.new(["x:read"])
    b = MapSet.new(["x:read", "x:write"])

    assert Permissions.subset?(a, b)
    refute Permissions.subset?(b, a)
    assert Permissions.subset?(MapSet.new(), a)
    assert Permissions.subset?(a, :all)
    assert Permissions.subset?(:all, :all)
    refute Permissions.subset?(:all, b)
  end

  test "describe/0 lists each role with its sorted permissions" do
    described = Permissions.describe()
    assert Enum.map(described, & &1.name) == Permissions.role_names() |> Enum.map(&to_string/1)
    assert %{permissions: :all} = Enum.find(described, &(&1.name == "owner"))

    for %{permissions: permissions} when is_list(permissions) <- described do
      assert permissions == Enum.sort(permissions)
    end
  end
end
