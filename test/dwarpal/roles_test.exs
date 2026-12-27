defmodule Dwarpal.RolesTest do
  # async: false — toggles the custom_roles config and config roles, both global.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Events, Members, Roles, Workspaces}

  setup do
    # A config role that holds roles:manage but only a narrow extra permission,
    # to exercise the reach check from something other than the owner.
    put_config(
      custom_roles: [enabled: true],
      roles: [
        owner: :all,
        admin: ["members:manage", "apps:manage", "settings:edit", "roles:manage"],
        billing_manager: ["roles:manage", "invoice:read"],
        member: [],
        viewer: []
      ]
    )

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner)
    %{owner: owner, workspace: workspace}
  end

  defp member_with(workspace, roles) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user, roles)
    user
  end

  defp scope(user, workspace), do: workspace_scope(user, workspace)

  describe "create/2" do
    test "an owner creates a custom role and it is listed", %{owner: owner, workspace: workspace} do
      assert {:ok, role} =
               Roles.create(scope(owner, workspace), %{
                 "name" => "billing",
                 "permissions" => ["invoice:read"]
               })

      assert role.name == "billing"
      assert role.permissions == ["invoice:read"]
      assert [%{name: "billing"}] = Roles.list(scope(owner, workspace))
    end

    test "the role grants its permissions to a member who holds it", %{
      owner: owner,
      workspace: workspace
    } do
      {:ok, _} =
        Roles.create(scope(owner, workspace), %{
          "name" => "billing",
          "permissions" => ["invoice:read"]
        })

      member = member_with(workspace, ["member"])

      assert {:ok, _} =
               Members.change_roles(scope(owner, workspace), member.id, ["member", "billing"])

      # The member's freshly built scope carries the custom role's permission.
      assert Dwarpal.can?(scope(member, workspace), "invoice:read")
    end

    test "a config role name is reserved", %{owner: owner, workspace: workspace} do
      assert {:error, :reserved} =
               Roles.create(scope(owner, workspace), %{"name" => "admin", "permissions" => []})
    end

    test "a permission the author does not hold is out of reach", %{workspace: workspace} do
      author = member_with(workspace, ["billing_manager"])

      # billing_manager holds invoice:read, so that is allowed...
      assert {:ok, _} =
               Roles.create(scope(author, workspace), %{
                 "name" => "readers",
                 "permissions" => ["invoice:read"]
               })

      # ...but not members:manage, which it does not hold.
      assert {:error, :beyond_reach} =
               Roles.create(scope(author, workspace), %{
                 "name" => "escalate",
                 "permissions" => ["members:manage"]
               })
    end

    test "without roles:manage it is forbidden", %{workspace: workspace} do
      member = member_with(workspace, ["member"])

      assert {:error, :forbidden} =
               Roles.create(scope(member, workspace), %{"name" => "x", "permissions" => []})
    end

    test "a duplicate name is rejected", %{owner: owner, workspace: workspace} do
      {:ok, _} =
        Roles.create(scope(owner, workspace), %{"name" => "billing", "permissions" => []})

      assert {:error, changeset} =
               Roles.create(scope(owner, workspace), %{"name" => "billing", "permissions" => []})

      assert "has already been taken" in errors_on(changeset).name
    end

    test "an invalid name is rejected", %{owner: owner, workspace: workspace} do
      assert {:error, changeset} =
               Roles.create(scope(owner, workspace), %{
                 "name" => "Has Spaces",
                 "permissions" => []
               })

      refute changeset.valid?
    end

    test "it is disabled when the feature is off", %{owner: owner, workspace: workspace} do
      put_config(custom_roles: [enabled: false])

      assert {:error, :disabled} =
               Roles.create(scope(owner, workspace), %{"name" => "billing", "permissions" => []})

      assert Roles.permission_table(workspace.id) == %{}
    end
  end

  describe "grantable_permissions/1" do
    test "an owner may grant anything in the catalog", %{owner: owner, workspace: workspace} do
      grantable = Roles.grantable_permissions(scope(owner, workspace))
      assert "members:manage" in grantable
      assert "roles:manage" in grantable
    end

    test "a limited author may grant only what they hold", %{workspace: workspace} do
      author = member_with(workspace, ["billing_manager"])
      grantable = Roles.grantable_permissions(scope(author, workspace))

      assert "invoice:read" in grantable
      refute "members:manage" in grantable
    end
  end

  describe "update/3 and delete/2" do
    setup %{owner: owner, workspace: workspace} do
      {:ok, role} =
        Roles.create(scope(owner, workspace), %{
          "name" => "billing",
          "permissions" => ["invoice:read"]
        })

      %{role: role}
    end

    test "update changes the permissions", %{owner: owner, workspace: workspace, role: role} do
      assert {:ok, updated} =
               Roles.update(scope(owner, workspace), role.id, %{"permissions" => []})

      assert updated.permissions == []
    end

    test "update cannot grant beyond reach", %{workspace: workspace, role: role} do
      author = member_with(workspace, ["billing_manager"])

      assert {:error, :beyond_reach} =
               Roles.update(scope(author, workspace), role.id, %{
                 "permissions" => ["members:manage"]
               })
    end

    test "delete strips the role from members who hold it", %{
      owner: owner,
      workspace: workspace,
      role: role
    } do
      member = member_with(workspace, ["member", "billing"])
      only = member_with(workspace, ["billing"])

      assert {:ok, _} = Roles.delete(scope(owner, workspace), role.id)

      assert Workspaces.get_membership(member, workspace).roles == ["member"]
      assert Workspaces.get_membership(only, workspace).roles == []
      assert Roles.list(scope(owner, workspace)) == []
    end

    test "a role holding more than the actor cannot be changed or deleted", %{
      owner: owner,
      workspace: workspace,
      role: role
    } do
      admin = member_with(workspace, ["admin"])

      assert {:error, :beyond_reach} =
               Roles.update(scope(admin, workspace), role.id, %{"permissions" => []})

      assert {:error, :beyond_reach} = Roles.delete(scope(admin, workspace), role.id)
      assert [%{permissions: ["invoice:read"]}] = Roles.list(scope(owner, workspace))
    end

    test "delete of an unknown role is not found", %{owner: owner, workspace: workspace} do
      assert {:error, :not_found} = Roles.delete(scope(owner, workspace), Ecto.UUID.generate())
    end
  end

  describe "events" do
    test "create, update and delete announce a roles change", %{
      owner: owner,
      workspace: workspace
    } do
      put_config(
        custom_roles: [enabled: true],
        pubsub: Dwarpal.TestPubSub,
        roles: [
          owner: :all,
          admin: ["members:manage", "roles:manage"],
          member: [],
          viewer: []
        ]
      )

      Events.subscribe(workspace.id)

      {:ok, role} =
        Roles.create(scope(owner, workspace), %{"name" => "billing", "permissions" => []})

      assert_receive {:dwarpal, :roles_changed, %{workspace_id: wid}}
      assert wid == workspace.id

      {:ok, _} = Roles.update(scope(owner, workspace), role.id, %{"permissions" => []})
      assert_receive {:dwarpal, :roles_changed, _}

      {:ok, _} = Roles.delete(scope(owner, workspace), role.id)
      assert_receive {:dwarpal, :roles_changed, _}
    end
  end
end
