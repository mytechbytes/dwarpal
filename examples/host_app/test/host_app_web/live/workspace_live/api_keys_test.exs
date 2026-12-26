defmodule HostAppWeb.WorkspaceLive.ApiKeysTest do
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.TestHelpers

  setup %{conn: conn} do
    owner = TestHelpers.confirmed_user_fixture()
    workspace = TestHelpers.workspace_fixture(owner, %{slug: "keys-host"})
    %{conn: log_in_user(conn, owner), workspace: workspace, owner: owner}
  end

  test "creates a key, shows the secret once, switches it off and deletes it", ctx do
    {:ok, lv, _} = live(ctx.conn, ~p"/w/keys-host/api-keys")

    lv |> form("#api_key_form", key: %{name: "Site"}) |> render_submit()
    assert render(lv) =~ "choose at least one"

    lv |> form("#api_key_form", key: %{name: "Site", scopes: ["invoice:read"]}) |> render_submit()
    assert has_element?(lv, "#api_key_secret", "dwk_")

    scope = TestHelpers.workspace_scope(ctx.owner, ctx.workspace)
    [key] = Dwarpal.ApiKeys.list(scope)

    lv |> element("#toggle_#{key.id}") |> render_click()
    assert has_element?(lv, "#key_#{key.id}", "Switched off")
    lv |> element("#delete_#{key.id}") |> render_click()
    assert has_element?(lv, "#no_api_keys")
  end

  test "needs api_keys:manage", ctx do
    member = TestHelpers.confirmed_user_fixture()
    TestHelpers.membership_fixture(ctx.workspace, member, ["member"])

    assert_raise Dwarpal.ForbiddenError, fn ->
      build_conn() |> log_in_user(member) |> live(~p"/w/keys-host/api-keys")
    end
  end
end
