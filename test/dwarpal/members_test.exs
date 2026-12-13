defmodule Dwarpal.MembersTest do
  # Turns on live updates and a callbacks module through global config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Events, Members, Scope, Workspaces}
  alias Dwarpal.Workspaces.Membership

  defmodule Callbacks do
    @behaviour Dwarpal.Callbacks
    @impl true
    def member_removed(workspace, user),
      do: send(self(), {:member_removed, workspace.id, user.id})
  end

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner)
    %{owner: owner, workspace: workspace}
  end

  defp add(workspace, roles) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user, roles)
    user
  end

  defp scope(user, workspace), do: workspace_scope(user, workspace)
  defp roles_of(workspace, user), do: Workspaces.get_membership(user, workspace).roles

  describe "list/1 and get/2" do
    test "lists members with their users, oldest first", %{owner: owner, workspace: workspace} do
      member = add(workspace, ["member"])

      # Rows made in the same second would tie, so set the order explicitly.
      TestRepo.update_all(
        from(m in Membership, where: m.user_id == ^owner.id),
        set: [inserted_at: ~U[2026-01-01 00:00:00Z]]
      )

      TestRepo.update_all(
        from(m in Membership, where: m.user_id == ^member.id),
        set: [inserted_at: ~U[2026-01-02 00:00:00Z]]
      )

      members = Members.list(scope(member, workspace))

      assert Enum.map(members, & &1.user.email) == [owner.email, member.email]
      assert Enum.map(members, & &1.roles) == [["owner"], ["member"]]
    end

    test "only lists this workspace", %{owner: owner, workspace: workspace} do
      add(workspace, ["member"])
      other_owner = confirmed_user_fixture()
      other = workspace_fixture(other_owner)

      assert length(Members.list(scope(owner, workspace))) == 2
      assert [%{user_id: id}] = Members.list(scope(other_owner, other))
      assert id == other_owner.id
    end

    test "get/2 finds a member, and nobody from another workspace or a bad id", %{
      owner: owner,
      workspace: workspace
    } do
      scope = scope(owner, workspace)
      assert {:ok, %Membership{user_id: id}} = Members.get(scope, owner.id)
      assert id == owner.id

      assert {:error, :not_found} = Members.get(scope, confirmed_user_fixture().id)
      assert {:error, :not_found} = Members.get(scope, "nope")
    end

    test "need a workspace in the scope" do
      scope = Scope.for_user(confirmed_user_fixture())
      assert_raise Dwarpal.MissingScopeError, fn -> Members.list(scope) end
      assert_raise Dwarpal.MissingScopeError, fn -> Members.get(scope, Ecto.UUID.generate()) end
    end
  end

  describe "change_roles/3" do
    test "an owner sets a member's roles", %{owner: owner, workspace: workspace} do
      member = add(workspace, ["member"])

      assert {:ok, %{roles: ["admin", "viewer"]}} =
               Members.change_roles(scope(owner, workspace), member.id, [
                 "admin",
                 "viewer",
                 "admin"
               ])

      assert roles_of(workspace, member) == ["admin", "viewer"]
    end

    test "an admin can change roles it holds the permissions for", %{
      owner: owner,
      workspace: workspace
    } do
      admin = add(workspace, ["admin"])
      member = add(workspace, ["member"])

      assert {:ok, _} =
               Members.change_roles(scope(admin, workspace), member.id, ["manager", "viewer"])

      assert roles_of(workspace, member) == ["manager", "viewer"]

      assert owner.id
    end

    test "an admin cannot make anyone an owner or give another admin more than it holds", %{
      workspace: workspace
    } do
      admin = add(workspace, ["admin"])
      member = add(workspace, ["member"])

      assert {:error, :forbidden} =
               Members.change_roles(scope(admin, workspace), member.id, ["owner"])

      assert {:error, :forbidden} =
               Members.change_roles(scope(admin, workspace), member.id, ["member", "owner"])

      assert roles_of(workspace, member) == ["member"]

      # Not even to itself.
      assert {:error, :forbidden} =
               Members.change_roles(scope(admin, workspace), admin.id, ["owner"])

      assert roles_of(workspace, admin) == ["admin"]
    end

    test "an admin cannot change or demote an owner", %{owner: owner, workspace: workspace} do
      admin = add(workspace, ["admin"])

      assert {:error, :forbidden} =
               Members.change_roles(scope(admin, workspace), owner.id, ["viewer"])

      assert roles_of(workspace, owner) == ["owner"]
    end

    test "a member without members:manage cannot change anything", %{workspace: workspace} do
      manager = add(workspace, ["manager"])
      member = add(workspace, ["member"])

      assert {:error, :forbidden} =
               Members.change_roles(scope(manager, workspace), member.id, ["viewer"])
    end

    test "roles must be known and not empty", %{owner: owner, workspace: workspace} do
      member = add(workspace, ["member"])
      scope = scope(owner, workspace)

      assert {:error, :unknown_role} = Members.change_roles(scope, member.id, ["superhero"])

      assert {:error, :unknown_role} =
               Members.change_roles(scope, member.id, ["member", "platform_admin"])

      assert {:error, :roles_required} = Members.change_roles(scope, member.id, [])
      assert roles_of(workspace, member) == ["member"]
    end

    test "an unknown member, or one from another workspace, is not found", %{
      owner: owner,
      workspace: workspace
    } do
      scope = scope(owner, workspace)
      stranger = confirmed_user_fixture()
      workspace_fixture(stranger)

      assert {:error, :not_found} = Members.change_roles(scope, stranger.id, ["viewer"])
      assert {:error, :not_found} = Members.change_roles(scope, "not-an-id", ["viewer"])
    end

    test "the last owner cannot be demoted, even by themselves (RP-07)", %{
      owner: owner,
      workspace: workspace
    } do
      assert {:error, :last_owner} =
               Members.change_roles(scope(owner, workspace), owner.id, ["admin"])

      assert roles_of(workspace, owner) == ["owner"]
    end

    test "an owner can be demoted once another owner exists", %{
      owner: owner,
      workspace: workspace
    } do
      second = add(workspace, ["owner"])

      assert {:ok, _} = Members.change_roles(scope(owner, workspace), owner.id, ["admin"])
      assert roles_of(workspace, owner) == ["admin"]

      # And now the second one is the last.
      assert {:error, :last_owner} =
               Members.change_roles(scope(second, workspace), second.id, ["admin"])
    end

    test "keeping the owner role among others is fine", %{owner: owner, workspace: workspace} do
      assert {:ok, %{roles: ["owner", "admin"]}} =
               Members.change_roles(scope(owner, workspace), owner.id, ["owner", "admin"])
    end

    test "a member can hold several roles and their permissions add up", %{
      owner: owner,
      workspace: workspace
    } do
      member = add(workspace, ["member"])
      {:ok, _} = Members.change_roles(scope(owner, workspace), member.id, ["viewer", "admin"])

      assert Dwarpal.can?(scope(member, workspace), "settings:edit")
    end
  end

  describe "transfer_ownership/3 (WS-09)" do
    test "promotes the target and steps the owner down, keeping other roles",
         %{workspace: workspace} do
      # An owner who also holds "manager" hands ownership to a member.
      actor = add(workspace, ["owner", "manager"])
      member = add(workspace, ["member"])

      assert {:ok, new_owner} = Members.transfer_ownership(scope(actor, workspace), member.id)

      assert "owner" in new_owner.roles
      assert "owner" in roles_of(workspace, member)
      assert roles_of(workspace, actor) == ["manager"]
    end

    test "keeps the target's existing roles alongside owner", %{
      owner: owner,
      workspace: workspace
    } do
      member = add(workspace, ["manager"])

      assert {:ok, _} =
               Members.transfer_ownership(scope(owner, workspace), member.id,
                 outgoing_roles: ["admin"]
               )

      assert Enum.sort(roles_of(workspace, member)) == ["manager", "owner"]
    end

    test "needs outgoing_roles when owner is the actor's only role",
         %{owner: owner, workspace: workspace} do
      member = add(workspace, ["member"])

      assert {:error, :roles_required} =
               Members.transfer_ownership(scope(owner, workspace), member.id)

      assert {:ok, _} =
               Members.transfer_ownership(scope(owner, workspace), member.id,
                 outgoing_roles: ["admin"]
               )

      assert roles_of(workspace, owner) == ["admin"]
      assert "owner" in roles_of(workspace, member)
    end

    test "a non-owner with members:manage cannot transfer", %{workspace: workspace} do
      admin = add(workspace, ["admin"])
      member = add(workspace, ["member"])

      assert {:error, :forbidden} =
               Members.transfer_ownership(scope(admin, workspace), member.id)
    end

    test "rejects transferring to yourself", %{owner: owner, workspace: workspace} do
      assert {:error, :cannot_transfer_to_self} =
               Members.transfer_ownership(scope(owner, workspace), owner.id)
    end

    test "rejects an unknown or non-member target", %{owner: owner, workspace: workspace} do
      assert {:error, :not_found} =
               Members.transfer_ownership(scope(owner, workspace), Ecto.UUID.generate(),
                 outgoing_roles: ["admin"]
               )
    end

    test "rejects an unknown outgoing role", %{owner: owner, workspace: workspace} do
      member = add(workspace, ["member"])

      assert {:error, :unknown_role} =
               Members.transfer_ownership(scope(owner, workspace), member.id,
                 outgoing_roles: ["wizard"]
               )
    end
  end

  describe "remove/2" do
    test "an owner removes a member", %{owner: owner, workspace: workspace} do
      member = add(workspace, ["member"])

      assert {:ok, %Membership{user_id: id}} = Members.remove(scope(owner, workspace), member.id)
      assert id == member.id
      refute Workspaces.get_membership(member, workspace)
      assert :error = Workspaces.load_scope(member, workspace.slug)
    end

    test "an admin removes a member but not an owner or another admin with more", %{
      owner: owner,
      workspace: workspace
    } do
      admin = add(workspace, ["admin"])
      member = add(workspace, ["member"])
      manager_admin = add(workspace, ["admin", "manager"])

      assert {:ok, _} = Members.remove(scope(admin, workspace), member.id)
      assert {:error, :forbidden} = Members.remove(scope(admin, workspace), owner.id)
      assert Workspaces.get_membership(owner, workspace)

      # Equal permissions: allowed.
      assert {:ok, _} = Members.remove(scope(admin, workspace), manager_admin.id)
    end

    test "someone without members:manage cannot remove", %{workspace: workspace} do
      viewer = add(workspace, ["viewer"])
      member = add(workspace, ["member"])
      assert {:error, :forbidden} = Members.remove(scope(viewer, workspace), member.id)
    end

    test "you cannot remove yourself, use leave/1", %{owner: owner, workspace: workspace} do
      assert {:error, :cannot_remove_self} = Members.remove(scope(owner, workspace), owner.id)
    end

    test "an unknown member is not found", %{owner: owner, workspace: workspace} do
      assert {:error, :not_found} = Members.remove(scope(owner, workspace), Ecto.UUID.generate())
      assert {:error, :not_found} = Members.remove(scope(owner, workspace), "bad")
    end

    test "a removed user no longer lands in the workspace", %{owner: owner, workspace: workspace} do
      member = add(workspace, ["member"])
      member = Workspaces.touch_last_used(member, workspace)
      assert Workspaces.landing_path(member)

      {:ok, _} = Members.remove(scope(owner, workspace), member.id)
      assert Workspaces.landing_path(member) == nil
    end
  end

  describe "leave/1" do
    test "a member leaves", %{workspace: workspace} do
      member = add(workspace, ["member"])

      assert {:ok, _} = Members.leave(scope(member, workspace))
      refute Workspaces.get_membership(member, workspace)
    end

    test "the last owner cannot leave, but can once another owner exists", %{
      owner: owner,
      workspace: workspace
    } do
      assert {:error, :last_owner} = Members.leave(scope(owner, workspace))
      assert Workspaces.get_membership(owner, workspace)

      add(workspace, ["owner"])
      assert {:ok, _} = Members.leave(scope(owner, workspace))
    end

    test "a personal workspace cannot be left" do
      put_config(workspace: [personal_workspace: true])
      user = confirmed_user_fixture()
      {:ok, workspace} = Workspaces.ensure_personal_workspace(user)

      assert {:error, :personal_workspace} = Members.leave(scope(user, workspace))
    end

    test "needs a signed-in user in a workspace", %{workspace: workspace} do
      assert {:error, :not_found} = Members.leave(Scope.new(workspace: workspace))
      assert_raise Dwarpal.MissingScopeError, fn -> Members.leave(Scope.new()) end
    end

    test "a user who is already out gets not found", %{workspace: workspace} do
      member = add(workspace, ["member"])
      scope = scope(member, workspace)
      {:ok, _} = Members.leave(scope)

      assert {:error, :not_found} = Members.leave(scope)
    end
  end

  describe "two people at once (RP-07)" do
    @tag :concurrency
    test "two owners cannot demote each other and leave none", %{
      owner: owner,
      workspace: workspace
    } do
      second = add(workspace, ["owner"])
      scopes = [scope(owner, workspace), scope(second, workspace)]

      # The connection is shared, so the two calls run one after the other; the
      # rule still has to hold when each sees the other as the remaining owner.
      results =
        for {sc, target} <- Enum.zip(scopes, [second, owner]) do
          Members.change_roles(sc, target.id, ["viewer"])
        end

      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &match?({:error, :forbidden}, &1)) == 1

      owners =
        TestRepo.all(
          from m in Membership, where: m.workspace_id == ^workspace.id and "owner" in m.roles
        )

      assert length(owners) == 1
    end
  end

  describe "a stale scope" do
    test "cannot be used after the user was demoted", %{owner: owner, workspace: workspace} do
      admin = add(workspace, ["admin"])
      member = add(workspace, ["member"])
      stale = scope(admin, workspace)

      {:ok, _} = Members.change_roles(scope(owner, workspace), admin.id, ["viewer"])

      assert Dwarpal.can?(stale, "members:manage")
      assert {:error, :forbidden} = Members.change_roles(stale, member.id, ["viewer"])
      assert {:error, :forbidden} = Members.remove(stale, member.id)
      assert roles_of(workspace, member) == ["member"]
    end

    test "cannot be used after the user was removed", %{owner: owner, workspace: workspace} do
      admin = add(workspace, ["admin"])
      member = add(workspace, ["member"])
      stale = scope(admin, workspace)

      {:ok, _} = Members.remove(scope(owner, workspace), admin.id)
      assert {:error, :forbidden} = Members.remove(stale, member.id)
    end

    test "a scope with no user cannot manage members", %{workspace: workspace} do
      job = Scope.new(workspace: workspace, permissions: :all)
      assert {:error, :forbidden} = Members.change_roles(job, Ecto.UUID.generate(), ["viewer"])
    end
  end

  describe "events and callbacks" do
    setup do
      put_config(pubsub: Dwarpal.TestPubSub, callbacks: Callbacks)
      :ok
    end

    test "a role change is announced to the workspace", %{owner: owner, workspace: workspace} do
      member = add(workspace, ["member"])
      Events.subscribe(workspace.id)

      {:ok, _} = Members.change_roles(scope(owner, workspace), member.id, ["viewer"])

      assert_receive {:dwarpal, :membership_changed,
                      %{user_id: user_id, change: :roles, workspace_id: wid}}

      assert {user_id, wid} == {member.id, workspace.id}
    end

    test "an ownership transfer is announced to both members", %{
      owner: owner,
      workspace: workspace
    } do
      member = add(workspace, ["member"])
      Events.subscribe(workspace.id)

      {:ok, _} =
        Members.transfer_ownership(scope(owner, workspace), member.id, outgoing_roles: ["admin"])

      assert_receive {:dwarpal, :membership_changed, %{user_id: a, change: :roles}}
      assert_receive {:dwarpal, :membership_changed, %{user_id: b, change: :roles}}
      assert Enum.sort([a, b]) == Enum.sort([owner.id, member.id])
    end

    test "a removal is announced and the callback runs", %{owner: owner, workspace: workspace} do
      member = add(workspace, ["member"])
      Events.subscribe(workspace.id)

      {:ok, _} = Members.remove(scope(owner, workspace), member.id)

      assert_receive {:dwarpal, :membership_changed, %{change: :removed}}
      assert_received {:member_removed, wid, uid}
      assert {wid, uid} == {workspace.id, member.id}
    end

    test "leaving is announced as leaving", %{workspace: workspace} do
      member = add(workspace, ["member"])
      Events.subscribe(workspace.id)

      {:ok, _} = Members.leave(scope(member, workspace))
      assert_receive {:dwarpal, :membership_changed, %{change: :left}}
      assert_received {:member_removed, _, _}
    end

    test "nothing is announced when the change is refused", %{owner: owner, workspace: workspace} do
      Events.subscribe(workspace.id)

      {:error, :last_owner} = Members.change_roles(scope(owner, workspace), owner.id, ["viewer"])
      refute_receive {:dwarpal, _, _}, 50
    end

    test "events are a no-op without pubsub", %{workspace: workspace} do
      put_config([])
      Dwarpal.Config.load!(Keyword.delete(Dwarpal.Config.get(), :pubsub))

      assert :ok = Events.subscribe(workspace.id)
      assert :ok = Events.membership_changed(workspace.id, Ecto.UUID.generate(), :roles)
      refute_receive {:dwarpal, _, _}, 20
    end

    test "topics are per workspace", %{workspace: workspace} do
      assert Events.topic(workspace.id) == "dwarpal:workspace:#{workspace.id}"
    end
  end
end
