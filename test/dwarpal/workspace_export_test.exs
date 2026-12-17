defmodule Dwarpal.WorkspaceExportTest do
  # async: false — toggles the workspace.export_enabled / custom_roles config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Roles, Settings, Workspaces}

  defmodule Callbacks do
    @behaviour Dwarpal.Callbacks
    @impl true
    def export_workspace_data(workspace), do: %{"invoices" => 3, "name" => workspace.name}
  end

  setup do
    put_config(
      workspace: [export_enabled: true],
      custom_roles: [enabled: true],
      callbacks: Callbacks
    )

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme"})
    %{owner: owner, workspace: workspace}
  end

  defp scope(user, workspace), do: workspace_scope(user, workspace)

  test "an owner exports the workspace's data", %{owner: owner, workspace: workspace} do
    assert {:ok, data} = Workspaces.export_workspace(scope(owner, workspace))

    assert data["workspace"]["name"] == "Acme"
    assert data["workspace"]["slug"] == workspace.slug
    assert [%{"email" => email, "roles" => ["owner"]}] = data["members"]
    assert email == owner.email

    # The host app's own data is merged under "app".
    assert data["app"] == %{"invoices" => 3, "name" => "Acme"}

    # Sections are present (possibly empty) for everything the workspace owns.
    assert Map.has_key?(data, "roles")
    assert Map.has_key?(data, "settings")
    assert Map.has_key?(data, "domains")
    assert Map.has_key?(data, "apps")
    assert Map.has_key?(data, "invitations")
    assert data["plan"]["name"]
  end

  test "custom roles and setting overrides are included", %{owner: owner, workspace: workspace} do
    {:ok, _} = Roles.create(scope(owner, workspace), %{"name" => "billing", "permissions" => []})
    {:ok, _} = Settings.put(scope(owner, workspace), "invitations.max_bulk_rows", 50)

    {:ok, data} = Workspaces.export_workspace(scope(owner, workspace))

    assert %{"name" => "billing", "permissions" => []} in data["roles"]
    assert %{"key" => "invitations.max_bulk_rows", "value" => 50} in data["settings"]
  end

  test "the export is JSON-encodable", %{owner: owner, workspace: workspace} do
    {:ok, data} = Workspaces.export_workspace(scope(owner, workspace))
    assert is_binary(Jason.encode!(data))
  end

  test "a non-owner member cannot export", %{workspace: workspace} do
    member = confirmed_user_fixture()
    membership_fixture(workspace, member, ["member"])

    assert {:error, :forbidden} = Workspaces.export_workspace(scope(member, workspace))
  end

  test "it is disabled when the feature is off", %{owner: owner, workspace: workspace} do
    put_config(workspace: [export_enabled: false])

    assert {:error, :disabled} = Workspaces.export_workspace(scope(owner, workspace))
  end

  test "a scope with no workspace is forbidden" do
    assert {:error, :forbidden} = Workspaces.export_workspace(Dwarpal.Scope.new())
  end
end
