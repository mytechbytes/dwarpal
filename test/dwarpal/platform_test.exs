defmodule Dwarpal.PlatformTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers

  alias Dwarpal.Platform

  test "grant/2 gives the role, once" do
    user = confirmed_user_fixture()
    assert user.platform_roles == []

    assert {:ok, user} = Platform.grant(user, "support")
    assert user.platform_roles == ["support"]
    assert {:ok, user} = Platform.grant(user, "support")
    assert user.platform_roles == ["support"]
    assert {:ok, user} = Platform.grant(user, "platform_admin")
    assert user.platform_roles == ["support", "platform_admin"]

    assert Dwarpal.Accounts.get_user!(user.id).platform_roles == ["support", "platform_admin"]
  end

  test "revoke/2 takes the role away, and is fine if it was not there" do
    {:ok, user} = Platform.grant(confirmed_user_fixture(), "support")

    assert {:ok, user} = Platform.revoke(user, "support")
    assert user.platform_roles == []
    assert {:ok, %{platform_roles: []}} = Platform.revoke(user, "support")
  end

  test "an unknown role is refused" do
    user = confirmed_user_fixture()
    assert {:error, :unknown_role} = Platform.grant(user, "superuser")
    assert {:error, :unknown_role} = Platform.revoke(user, "superuser")
    assert {:error, :unknown_role} = Platform.grant(user, "owner")
  end

  test "works from a stale user struct" do
    user = confirmed_user_fixture()
    {:ok, _} = Platform.grant(user, "support")

    # `user` still has no roles, but the change builds on what is saved.
    assert {:ok, %{platform_roles: ["support", "platform_admin"]}} =
             Platform.grant(user, "platform_admin")
  end

  test "permissions/1 lists what the user's platform roles allow" do
    {:ok, support} = Platform.grant(confirmed_user_fixture(), "support")

    assert Platform.permissions(support) ==
             MapSet.new([
               "platform_workspaces:read",
               "platform_users:read",
               "platform_users:impersonate"
             ])

    {:ok, admin} = Platform.grant(confirmed_user_fixture(), "platform_admin")
    assert Platform.permissions(admin) == :all
    assert Platform.permissions(confirmed_user_fixture()) == MapSet.new()
  end
end
