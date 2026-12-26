defmodule HostAppWeb.WorkspaceLive.WebhooksTest do
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.TestHelpers

  setup %{conn: conn} do
    owner = TestHelpers.confirmed_user_fixture()
    workspace = TestHelpers.workspace_fixture(owner, %{slug: "hook-host"})
    %{conn: log_in_user(conn, owner), workspace: workspace, owner: owner}
  end

  test "adds an endpoint, shows the secret once, tests and deletes it", %{conn: conn} = ctx do
    {:ok, lv, _} = live(conn, ~p"/w/hook-host/webhooks")

    lv
    |> form("#webhook_form", endpoint: %{url: "https://127.0.0.1", events: ["invoice.sent"]})
    |> render_submit()

    assert render(lv) =~ "must be a public https address"

    lv
    |> form("#webhook_form",
      endpoint: %{url: "https://93.184.216.34/h", events: ["invoice.sent"]}
    )
    |> render_submit()

    assert has_element?(lv, "#webhook_secret", "whsec_")

    scope = TestHelpers.workspace_scope(ctx.owner, ctx.workspace)

    [endpoint] = Dwarpal.Webhooks.list_endpoints(scope)
    lv |> element("#test_#{endpoint.id}") |> render_click()
    assert render(lv) =~ "webhook.test"
    lv |> element("#rotate_#{endpoint.id}") |> render_click()
    lv |> element("#toggle_#{endpoint.id}") |> render_click()
    assert render(lv) =~ "Switched off"
    lv |> element("#delete_#{endpoint.id}") |> render_click()
    assert has_element?(lv, "#no_endpoints")
  end

  test "needs webhooks:manage", ctx do
    member = TestHelpers.confirmed_user_fixture()
    TestHelpers.membership_fixture(ctx.workspace, member, ["member"])

    assert_raise Dwarpal.ForbiddenError, fn ->
      build_conn() |> log_in_user(member) |> live(~p"/w/hook-host/webhooks")
    end
  end
end
