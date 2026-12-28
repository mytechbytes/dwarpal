defmodule Dwarpal.PeopleWithoutLoginTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Members, Workspaces}
  alias Dwarpal.Accounts.User

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "floor"})
    %{owner: owner, workspace: workspace, scope: scope_of(owner)}
  end

  defp scope_of(user) do
    {:ok, scope} = Workspaces.load_scope(user, "floor")
    scope
  end

  defp add(scope, attrs \\ %{}),
    do: Members.create_person(scope, Map.merge(%{name: "Ramu", roles: ["member"]}, attrs))

  defp invite_link(scope, user_id, email) do
    result = Members.invite_to_sign_in(scope, user_id, email, &"http://x/enable/#{&1}")
    {result, last_token()}
  end

  defp last_token do
    receive do
      {:email, %{text_body: body}} ->
        [_, token] = Regex.run(~r{http://x/enable/(\S+)}, body)
        token
    after
      0 -> nil
    end
  end

  describe "create_person/2" do
    test "adds a member with a name and no way to sign in", %{scope: scope} do
      assert {:ok, member} = add(scope)

      assert member.user.email == nil
      assert member.user.name == "Ramu"
      refute User.can_sign_in?(member.user)
      assert User.label(member.user) == "Ramu"
      assert member.roles == ["member"]
      assert Enum.any?(Members.list(scope), &(&1.user_id == member.user_id))
    end

    test "keeps a contact address without reserving it", %{scope: scope} do
      assert {:ok, member} = add(scope, %{email: "ramu@floor.test"})

      assert member.user.email == nil
      assert member.user.contact_email == "ramu@floor.test"
      # The real owner of the address can still register.
      assert {:ok, _} = Accounts.register_user(valid_user_attributes(email: "ramu@floor.test"))
    end

    test "refuses what an invitation should be used for", %{scope: scope, owner: owner} do
      assert add(scope, %{email: owner.email}) == {:error, :email_taken}
      assert add(scope, %{roles: ["owner"]}) == {:error, :forbidden}
      assert {:error, %Ecto.Changeset{}} = add(scope, %{name: "  "})
      assert {:error, %Ecto.Changeset{}} = add(scope, %{email: "not an address"})
    end

    test "needs members:manage", %{workspace: workspace} do
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["member"])

      assert add(scope_of(member)) == {:error, :forbidden}
    end

    test "cannot be made owner", %{scope: scope} do
      {:ok, member} = add(scope)

      assert Members.transfer_ownership(scope, member.user_id) == {:error, :cannot_sign_in}

      assert Members.change_roles(scope, member.user_id, ["owner"]) ==
               {:error, :cannot_sign_in}
    end

    test "removing them removes the record", %{scope: scope} do
      {:ok, member} = add(scope)

      assert {:ok, _} = Members.remove(scope, member.user_id)
      assert Accounts.get_user(member.user_id) == nil
    end
  end

  describe "turning on sign-in" do
    test "claims the address only when the link is used", %{scope: scope} do
      {:ok, member} = add(scope)

      assert {{:ok, _}, token} = invite_link(scope, member.user_id, "ramu@floor.test")
      assert Accounts.get_user!(member.user_id).email == nil

      assert {:ok, user} = Accounts.enable_sign_in(token)
      assert user.email == "ramu@floor.test"
      assert Accounts.confirmed?(user)
      assert Accounts.enable_sign_in(token) == {:error, :not_found}
      assert {:ok, _} = Workspaces.load_scope(user, "floor")
    end

    test "fails if someone else took the address meanwhile", %{scope: scope} do
      {:ok, member} = add(scope)
      {{:ok, _}, token} = invite_link(scope, member.user_id, "ramu@floor.test")
      {:ok, _} = Accounts.register_user(valid_user_attributes(email: "ramu@floor.test"))

      assert Accounts.enable_sign_in(token) == {:error, :email_taken}
    end
  end

  describe "switching a member's access off" do
    setup %{workspace: workspace} do
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["admin"])
      %{member: member}
    end

    test "closes this workspace and no other", %{scope: scope, member: member} do
      other = workspace_fixture(member, %{slug: "their-own"})
      before = scope_of(member)

      assert {:ok, _} = Members.disable_access(scope, member.id)

      assert Workspaces.load_scope(member, "floor") == :error
      assert Enum.map(Workspaces.list_workspaces(member), &elem(&1, 0).id) == [other.id]
      # A page already open can do nothing either.
      assert Members.check_grant(before, []) == {:error, :forbidden}

      assert {:ok, _} = Members.enable_access(scope, member.id)
      assert {:ok, _} = Workspaces.load_scope(member, "floor")
    end

    test "not for oneself or an owner", %{scope: scope, owner: owner, member: member} do
      assert Members.disable_access(scope, owner.id) == {:error, :cannot_remove_self}
      assert Members.disable_access(scope_of(member), owner.id) == {:error, :forbidden}
    end
  end
end
