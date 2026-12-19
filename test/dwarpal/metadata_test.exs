defmodule Dwarpal.MetadataTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.TestHelpers
  import Dwarpal.ConfigHelpers

  alias Dwarpal.{Accounts, Metadata, Workspaces}

  describe "merge/2" do
    test "adds keys as strings and removes a key set to nil" do
      assert Metadata.merge(%{"a" => 1, "b" => 2}, %{a: 10, c: 3, b: nil}) ==
               %{"a" => 10, "c" => 3}
    end
  end

  describe "users" do
    test "start with an empty map" do
      assert confirmed_user_fixture().metadata == %{}
    end

    test "put_user_metadata/2 merges, keeps other keys and persists" do
      user = confirmed_user_fixture()
      {:ok, user} = Accounts.put_user_metadata(user, %{"phone" => "123", "tags" => ["a", "b"]})
      {:ok, user} = Accounts.put_user_metadata(user, %{"company" => %{"name" => "Acme"}})

      assert Accounts.get_user!(user.id).metadata == %{
               "phone" => "123",
               "tags" => ["a", "b"],
               "company" => %{"name" => "Acme"}
             }

      {:ok, user} = Accounts.put_user_metadata(user, %{"phone" => nil})
      refute Map.has_key?(Accounts.get_user!(user.id).metadata, "phone")
    end

    test "refuses a map that is too big or cannot be JSON" do
      user = confirmed_user_fixture()

      big = %{"blob" => String.duplicate("x", Metadata.max_bytes())}
      assert {:error, cs} = Accounts.put_user_metadata(user, big)
      assert %{metadata: [msg]} = errors_on(cs)
      assert msg =~ "too big"

      assert {:error, cs} = Accounts.put_user_metadata(user, %{"pid" => self()})
      assert %{metadata: [msg]} = errors_on(cs)
      assert msg =~ "JSON"

      assert Accounts.get_user!(user.id).metadata == %{}
    end

    test "registration and the profile form cannot set it" do
      {:ok, user} =
        Accounts.register_user(
          valid_user_attributes(%{metadata: %{"admin" => true}, name: "Ann"})
        )

      assert user.metadata == %{}
      {:ok, user} = Accounts.update_user_profile(user, %{metadata: %{"x" => 1}})
      assert user.metadata == %{}
    end

    test "is part of the account export" do
      user = confirmed_user_fixture()
      {:ok, user} = Accounts.put_user_metadata(user, %{"phone" => "123"})
      assert Accounts.export_user_data(user)["account"]["metadata"] == %{"phone" => "123"}
    end
  end

  describe "workspaces" do
    setup do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner)
      %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
    end

    test "put_workspace_metadata/2 merges and persists", %{scope: scope, workspace: ws} do
      assert Workspaces.get_workspace(ws.id).metadata == %{}
      {:ok, _} = Workspaces.put_workspace_metadata(scope, %{"industry" => "retail"})
      {:ok, updated} = Workspaces.put_workspace_metadata(scope, %{"size" => 12})

      assert updated.metadata == %{"industry" => "retail", "size" => 12}
      assert Workspaces.get_workspace(ws.id).metadata == updated.metadata
    end

    test "needs settings:edit", %{workspace: ws} do
      member = confirmed_user_fixture()
      membership_fixture(ws, member, ["viewer"])

      assert {:error, :forbidden} =
               Workspaces.put_workspace_metadata(workspace_scope(member, ws), %{"a" => 1})
    end

    test "is part of the workspace export", %{scope: scope} do
      put_config(workspace: [export_enabled: true])
      {:ok, _} = Workspaces.put_workspace_metadata(scope, %{"industry" => "retail"})
      {:ok, data} = Workspaces.export_workspace(workspace_scope(scope.user, scope.workspace))
      assert data["workspace"]["metadata"] == %{"industry" => "retail"}
    end

    test "the settings form cannot set it", %{scope: scope, workspace: ws} do
      {:ok, updated} =
        Workspaces.update_workspace(scope, %{"name" => "Renamed", "metadata" => %{"x" => 1}})

      assert updated.name == "Renamed"
      assert Workspaces.get_workspace(ws.id).metadata == %{}
    end
  end
end
