defmodule Dwarpal.PermissionApiTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers

  alias Dwarpal.{ForbiddenError, Scope}

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner)
    admin = confirmed_user_fixture()
    membership_fixture(workspace, admin, ["admin"])
    viewer = confirmed_user_fixture()
    membership_fixture(workspace, viewer, ["viewer"])

    %{
      owner: workspace_scope(owner, workspace),
      admin: workspace_scope(admin, workspace),
      viewer: workspace_scope(viewer, workspace)
    }
  end

  describe "can?/2" do
    test "an owner can do anything", %{owner: scope} do
      assert Dwarpal.can?(scope, "settings:edit")
      assert Dwarpal.can?(scope, "anything:else")
    end

    test "other roles can do what their role lists", %{admin: admin, viewer: viewer} do
      assert Dwarpal.can?(admin, "settings:edit")
      refute Dwarpal.can?(admin, "invoice:create")
      refute Dwarpal.can?(viewer, "settings:edit")
    end

    test "anonymous scopes, scopes outside a workspace and nil can do nothing" do
      refute Dwarpal.can?(Scope.new(), "settings:edit")
      refute Dwarpal.can?(Scope.new(permissions: :all), "settings:edit")
      refute Dwarpal.can?(nil, "settings:edit")
      refute Dwarpal.can?(Scope.for_user(confirmed_user_fixture()), "settings:edit")
    end

    test "a check runs no database query", %{admin: scope} do
      parent = self()
      handler = "can-#{System.unique_integer()}"

      :telemetry.attach(
        handler,
        [:dwarpal, :test_repo, :query],
        fn _, _, _, _ -> if self() == parent, do: send(parent, :query) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      Dwarpal.can?(scope, "settings:edit")
      Dwarpal.can?(scope, "invoice:create")
      Dwarpal.authorize!(scope, "settings:edit")
      Dwarpal.platform_can?(scope, "platform_users:read")

      refute_received :query
    end
  end

  describe "authorize!/2" do
    test "returns :ok when allowed", %{admin: scope} do
      assert Dwarpal.authorize!(scope, "settings:edit") == :ok
    end

    test "raises a 403 naming the permission when not", %{viewer: scope} do
      error = assert_raise ForbiddenError, fn -> Dwarpal.authorize!(scope, "settings:edit") end

      assert error.permission == "settings:edit"
      assert Exception.message(error) =~ "settings:edit"
      assert Plug.Exception.status(error) == 403
    end

    test "raises for a missing scope" do
      missing = Process.get(:no_such_scope)
      assert_raise ForbiddenError, fn -> Dwarpal.authorize!(missing, "settings:edit") end
      assert Exception.message(%ForbiddenError{}) =~ "do not have access"
    end
  end

  describe "platform permissions (RP-06)" do
    test "come from the user's platform roles, in any workspace" do
      support = confirmed_user_fixture()
      {:ok, support} = Dwarpal.Platform.grant(support, "support")
      scope = Scope.for_user(support)

      assert Dwarpal.platform_can?(scope, "platform_users:read")
      refute Dwarpal.platform_can?(scope, "platform_users:delete")
      assert Dwarpal.platform_authorize!(scope, "platform_users:read") == :ok

      assert_raise ForbiddenError, fn ->
        Dwarpal.platform_authorize!(scope, "platform_users:delete")
      end
    end

    test "a platform admin can do anything on the platform" do
      {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
      assert Dwarpal.platform_can?(Scope.for_user(admin), "platform_any:thing")
    end

    test "are not checked by the workspace check, and give no workspace access", %{owner: owner} do
      {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
      scope = Scope.for_user(admin)

      refute Dwarpal.can?(scope, "settings:edit")
      assert :error = Dwarpal.Workspaces.load_scope(admin, owner.workspace.slug)
    end

    test "follow the user into a workspace scope" do
      workspace = workspace_fixture()
      {:ok, member} = Dwarpal.Platform.grant(confirmed_user_fixture(), "support")
      membership_fixture(workspace, member, ["viewer"])

      scope = workspace_scope(member, workspace)
      assert Dwarpal.platform_can?(scope, "platform_users:read")
      refute Dwarpal.can?(scope, "settings:edit")
    end

    test "nobody else has any" do
      refute Dwarpal.platform_can?(nil, "platform_users:read")
      refute Dwarpal.platform_can?(Scope.new(), "platform_users:read")
      refute Dwarpal.platform_can?(Scope.new(platform_permissions: :all), "platform_users:read")

      refute Dwarpal.platform_can?(
               Scope.for_user(confirmed_user_fixture()),
               "platform_users:read"
             )
    end
  end
end
