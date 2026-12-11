defmodule Dwarpal.ComponentsTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers
  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias Dwarpal.{Components, Scope}

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner)
    viewer = confirmed_user_fixture()
    membership_fixture(workspace, viewer, ["viewer"])
    {:ok, support} = Dwarpal.Platform.grant(confirmed_user_fixture(), "support")
    membership_fixture(workspace, support, ["viewer"])

    %{
      owner: workspace_scope(owner, workspace),
      viewer: workspace_scope(viewer, workspace),
      support: workspace_scope(support, workspace)
    }
  end

  defp render_can(assigns) do
    assigns = Map.merge(%{platform: false}, assigns)

    rendered_to_string(~H"""
    <Components.can scope={@scope} permission={@permission} platform={@platform}>
      shown
      <:otherwise>hidden</:otherwise>
    </Components.can>
    """)
  end

  test "shows the content to a user who holds the permission", %{owner: owner} do
    html = render_can(%{scope: owner, permission: "invoice:create"})
    assert html =~ "shown"
    refute html =~ "hidden"
  end

  test "shows the otherwise content to one who does not", %{viewer: viewer} do
    html = render_can(%{scope: viewer, permission: "settings:edit"})
    assert html =~ "hidden"
    refute html =~ "shown"
  end

  test "shows nothing when there is no otherwise slot", %{viewer: viewer} do
    assigns = %{scope: viewer}

    html =
      rendered_to_string(~H"""
      <Components.can scope={@scope} permission="settings:edit">shown</Components.can>
      """)

    refute html =~ "shown"
  end

  test "anonymous scopes see the otherwise content" do
    assert render_can(%{scope: Scope.new(), permission: "settings:edit"}) =~ "hidden"
  end

  test "can check a platform permission", %{viewer: viewer, support: support} do
    assert render_can(%{scope: support, permission: "platform_users:read", platform: true}) =~
             "shown"

    assert render_can(%{scope: viewer, permission: "platform_users:read", platform: true}) =~
             "hidden"
  end
end
