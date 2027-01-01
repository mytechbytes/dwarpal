defmodule HostAppWeb.SubdomainLinksTest do
  # With workspaces on hosts of their own, the screens on the main host have to
  # send people to another host.
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.{Invitations, Notifications}

  setup %{conn: conn} do
    original = Dwarpal.Config.get()
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    original
    |> Keyword.update(:workspace, [], fn workspace ->
      Keyword.merge(workspace,
        resolver: Dwarpal.Workspaces.Resolver.Subdomain,
        subdomain: Keyword.merge(workspace[:subdomain] || [], base: "example.test")
      )
    end)
    |> Dwarpal.Config.load!()

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "own-host"})
    %{conn: log_in_user(conn, owner), owner: owner, workspace: workspace}
  end

  # The routes here still have `/w/:slug`: only the host matters to these tests.
  defp address(slug, rest \\ ""), do: Dwarpal.Workspaces.link(slug, rest)

  test "the list of workspaces links to each one's host", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/workspaces")
    assert has_element?(lv, ~s|#workspace_own-host a[href="#{address("own-host")}"]|)
    assert address("own-host") =~ "//own-host.example.test"
  end

  test "a new workspace opens on its host", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/workspaces/new")

    assert {:error, {:redirect, %{to: to}}} =
             lv
             |> form("#workspace_form", workspace: %{name: "Fresh", slug: "fresh-one"})
             |> render_submit()

    assert to == address("fresh-one")
  end

  test "an accepted invitation leads to the workspace's host", ctx do
    invitee = confirmed_user_fixture()
    scope = workspace_scope(ctx.owner, ctx.workspace)

    {:ok, _} =
      Invitations.invite(scope, invitee.email, ["member"], fn token ->
        send(self(), {:token, token})
        "http://localhost/invitations/#{token}"
      end)

    assert_received {:token, token}
    conn = build_conn() |> log_in_user(invitee) |> post(~p"/invitations/#{token}/accept")

    assert redirected_to(conn) == address("own-host")
  end

  test "a workspace's notification links to its host", ctx do
    {:ok, [note]} =
      Notifications.notify([ctx.owner], :announcement, %{
        title: "Look",
        path: "/members",
        workspace: ctx.workspace
      })

    {:ok, lv, _} = live(ctx.conn, ~p"/users/notifications")

    assert {:error, {:redirect, %{to: to}}} = lv |> element("#open_#{note.id}") |> render_click()
    assert to == address("own-host", "/members")
  end
end
