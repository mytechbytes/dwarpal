defmodule Dwarpal.AuditTest do
  # Config, rate limits and callbacks are global.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TelemetryHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Apps, Audit, Auth, Invitations, Members, Scope, Settings, Tenant, Workspaces}
  alias Dwarpal.Audit.Event
  alias Dwarpal.RateLimit.ETS

  setup do
    ETS.reset()
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Audit Co", slug: "audit-co"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp events(action), do: TestRepo.all(from e in Event, where: e.action == ^action)

  defp stamp(action, at) do
    TestRepo.update_all(from(e in Event, where: e.action == ^action), set: [inserted_at: at])
  end

  defp add(workspace, roles) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user, roles)
    user
  end

  describe "log/2" do
    test "records who, where, what and from which address", %{owner: owner, workspace: workspace} do
      assert :ok =
               Audit.log("custom.thing",
                 workspace: workspace,
                 actor: owner,
                 ip: "1.2.3.4",
                 metadata: %{count: 2, nested: %{ok: true}}
               )

      assert [event] = events("custom.thing")
      assert event.workspace_id == workspace.id
      assert event.actor_id == owner.id
      assert event.ip == "1.2.3.4"
      assert event.metadata == %{"count" => 2, "nested" => %{"ok" => true}}
      assert %DateTime{} = event.inserted_at
    end

    test "takes ids as well as structs, and everything is optional", %{
      owner: owner,
      workspace: workspace
    } do
      Audit.log("by.id", workspace: workspace.id, actor: owner.id)
      Audit.log("bare")

      assert [%{workspace_id: wid, actor_id: aid}] = events("by.id")
      assert {wid, aid} == {workspace.id, owner.id}
      assert [%{workspace_id: nil, actor_id: nil, metadata: %{}, ip: nil}] = events("bare")
    end

    test "events outlive the user and the workspace they point to", %{
      owner: owner,
      workspace: workspace
    } do
      Audit.log("kept", workspace: workspace, actor: owner)

      TestRepo.delete_all(
        from m in Dwarpal.Workspaces.Membership, where: m.workspace_id == ^workspace.id
      )

      TestRepo.delete!(workspace)
      TestRepo.delete!(owner)

      assert [%{workspace_id: nil, actor_id: nil}] = events("kept")
    end
  end

  describe "list/2" do
    test "needs audit:read", %{workspace: workspace} do
      admin = add(workspace, ["admin"])
      assert_raise Dwarpal.ForbiddenError, fn -> Audit.list(workspace_scope(admin, workspace)) end
    end

    test "gives the owner the newest events of their workspace first", %{
      workspace: workspace,
      scope: scope,
      owner: owner
    } do
      for n <- 1..3 do
        Audit.log("seq.#{n}", workspace: workspace, actor: owner)

        TestRepo.update_all(from(e in Event, where: e.action == ^"seq.#{n}"),
          set: [inserted_at: DateTime.add(~U[2026-01-01 00:00:00Z], n)]
        )
      end

      assert ["seq.3", "seq.2"] = scope |> Audit.list(limit: 2) |> Enum.map(& &1.action)
      assert [%{action: "seq.2"}] = Audit.list(scope, action: "seq.2")
    end

    test "a role given audit:read can read", %{workspace: workspace} do
      put_config(roles: [auditor: ["audit:read"]])
      auditor = add(workspace, ["auditor"])
      Audit.log("visible", workspace: workspace)

      assert [%{action: "visible"}] =
               Audit.list(workspace_scope(auditor, workspace), action: "visible")
    end

    test "never shows another workspace's or an account's events", %{scope: scope, owner: owner} do
      other = workspace_fixture(confirmed_user_fixture(), %{slug: "someone-else"})
      Audit.log("theirs", workspace: other)
      Audit.log("account.thing", actor: owner)
      Audit.log("mine", workspace: scope.workspace)

      assert ["mine"] =
               scope
               |> Audit.list()
               |> Enum.map(& &1.action)
               |> Enum.filter(&(&1 in ["theirs", "account.thing", "mine"]))
    end

    test "needs a workspace" do
      assert_raise Dwarpal.ForbiddenError, fn -> Audit.list(Scope.new()) end
    end

    test "filters by actor and by a date range, and preloads the actor", %{
      workspace: workspace,
      scope: scope,
      owner: owner
    } do
      other = add(workspace, ["admin"])

      Audit.log("by.owner", workspace: workspace, actor: owner)
      stamp("by.owner", ~U[2026-06-15 12:00:00Z])
      Audit.log("by.other", workspace: workspace, actor: other)
      stamp("by.other", ~U[2026-06-20 12:00:00Z])

      assert [%{action: "by.owner", actor: %{id: owner_id}}] = Audit.list(scope, actor: owner.id)
      assert owner_id == owner.id

      assert ["by.other", "by.owner"] =
               scope
               |> Audit.list()
               |> Enum.map(& &1.action)
               |> Enum.filter(&(&1 in ~w(by.owner by.other)))

      assert ["by.owner"] =
               scope
               |> Audit.list(since: ~U[2026-06-10 00:00:00Z], until: ~U[2026-06-18 00:00:00Z])
               |> Enum.map(& &1.action)
    end
  end

  describe "paging" do
    test "count/2 and :offset page through the same filtered list", %{
      workspace: workspace,
      scope: scope
    } do
      for n <- 1..5, do: Audit.log("page.event", workspace: workspace, metadata: %{n: n})
      Audit.log("other.event", workspace: workspace)

      assert Audit.count(scope, action: "page.event") == 5

      pages =
        for offset <- [0, 2, 4] do
          scope |> Audit.list(action: "page.event", limit: 2, offset: offset) |> Enum.map(& &1.id)
        end

      assert Enum.map(pages, &length/1) == [2, 2, 1]
      assert pages |> List.flatten() |> Enum.uniq() |> length() == 5
    end

    test "count/2 needs audit:read", %{workspace: workspace} do
      assert_raise Dwarpal.ForbiddenError, fn ->
        Audit.count(workspace_scope(add(workspace, ["member"]), workspace))
      end
    end
  end

  describe "export_csv/2" do
    test "a cell that reads as a spreadsheet formula is kept as text", %{
      workspace: workspace,
      scope: scope,
      owner: owner
    } do
      Audit.log("=HYPERLINK(1)", workspace: workspace, actor: owner)

      assert Audit.export_csv(scope, action: "=HYPERLINK(1)") =~ ",'=HYPERLINK(1),"
    end

    test "needs audit:read", %{workspace: workspace} do
      admin = add(workspace, ["admin"])

      assert_raise Dwarpal.ForbiddenError, fn ->
        Audit.export_csv(workspace_scope(admin, workspace))
      end
    end

    test "returns the filtered events as CSV with a header and escaped fields", %{
      workspace: workspace,
      scope: scope,
      owner: owner
    } do
      Audit.log("note.added", workspace: workspace, actor: owner, metadata: %{"note" => "x,y"})

      csv = Audit.export_csv(scope, action: "note.added")
      [header, row | _] = String.split(csv, "\r\n", trim: true)

      assert header == "Time,Action,Actor,IP,Metadata"
      assert row =~ "note.added"
      assert row =~ owner.email
      # The metadata JSON holds a comma and quotes, so the field is wrapped and
      # its quotes doubled (RFC 4180).
      assert row =~ ~s("{""note"":""x,y""}")
    end
  end

  describe "prune/1" do
    test "deletes events older than the given days", %{workspace: workspace} do
      Audit.log("old", workspace: workspace)
      Audit.log("new", workspace: workspace)

      TestRepo.update_all(from(e in Event, where: e.action == "old"),
        set: [inserted_at: DateTime.add(DateTime.utc_now(), -40 * 86_400)]
      )

      assert Audit.prune(30) == 1
      assert events("old") == []
      assert [_] = events("new")
      assert Audit.prune(30) == 0
    end
  end

  describe "events from the rest of Dwarpal" do
    test "a role change, removal and leaving", %{scope: scope, workspace: workspace} do
      member = add(workspace, ["member"])
      leaver = add(workspace, ["viewer"])
      gone = add(workspace, ["viewer"])

      {:ok, _} = Members.change_roles(scope, member.id, ["manager", "viewer"])
      {:ok, _} = Members.remove(scope, gone.id)
      {:ok, _} = Members.leave(workspace_scope(leaver, workspace))

      assert [%{actor_id: actor, workspace_id: wid, metadata: meta}] =
               events("member.roles_changed")

      assert actor == scope.user.id
      assert wid == workspace.id
      assert meta == %{"user_id" => member.id, "roles" => ["manager", "viewer"]}

      assert [%{metadata: %{"user_id" => removed}}] = events("member.removed")
      assert removed == gone.id

      assert [%{actor_id: left_actor}] = events("member.left")
      assert left_actor == leaver.id
    end

    test "a refused change is not recorded", %{workspace: workspace} do
      viewer = add(workspace, ["viewer"])

      {:error, :forbidden} =
        Members.change_roles(workspace_scope(viewer, workspace), viewer.id, ["owner"])

      assert events("member.roles_changed") == []
    end

    test "invitations: sent, resent, revoked and accepted", %{scope: scope} do
      url = &"http://x/#{&1}"
      {:ok, invitation} = Invitations.invite(scope, "new@example.com", ["member"], url)
      {:ok, _} = Invitations.resend(scope, invitation.id, url)
      {:ok, other} = Invitations.invite(scope, "gone@example.com", ["viewer"], url)
      {:ok, _} = Invitations.revoke(scope, other.id)

      person = confirmed_user_fixture(%{email: "joiner@example.com"})
      {:ok, joining} = Invitations.invite(scope, person.email, ["member"], url)
      assert_received {:email, %{to: [{"", "joiner@example.com"}], text_body: body}}
      [_, token] = Regex.run(~r{http://x/(\S+)}, body)
      {:ok, _} = Invitations.accept(person, token)

      assert [%{metadata: %{"email" => "new@example.com", "roles" => ["member"]}}] =
               events("invitation.resent")

      assert length(events("invitation.sent")) == 3
      assert [%{metadata: %{"email" => "gone@example.com"}}] = events("invitation.revoked")

      assert [%{actor_id: actor, metadata: %{"roles" => ["member"]}}] =
               events("invitation.accepted")

      assert actor == person.id
      _ = joining
    end

    test "the invitation token never reaches the log", %{scope: scope} do
      {:ok, _} = Invitations.invite(scope, "t@example.com", ["member"], &"http://x/#{&1}")
      assert_received {:email, %{text_body: body}}
      [_, token] = Regex.run(~r{http://x/(\S+)}, body)

      refute Enum.any?(TestRepo.all(Event), &(inspect(&1) =~ token))
    end

    test "inviting is limited per person", %{scope: scope} do
      put_config(rate_limits: [invite: {2, :hour}])
      url = &"http://x/#{&1}"

      assert {:ok, _} = Invitations.invite(scope, "a@example.com", ["member"], url)
      assert {:ok, _} = Invitations.invite(scope, "b@example.com", ["member"], url)

      assert {:error, {:rate_limited, seconds}} =
               Invitations.invite(scope, "c@example.com", ["member"], url)

      assert seconds in 1..3601

      # A resend sends mail too.
      [first | _] = elem(Invitations.list(scope), 1)
      assert {:error, {:rate_limited, _}} = Invitations.resend(scope, first.id, url)
      assert length(events("invitation.sent")) == 2
    end

    test "a refused invite does not use up the allowance", %{scope: scope, workspace: workspace} do
      put_config(rate_limits: [invite: {1, :hour}])
      viewer = add(workspace, ["viewer"])
      viewer_scope = workspace_scope(viewer, workspace)

      for _ <- 1..3,
          do:
            assert(
              {:error, :forbidden} =
                Invitations.invite(viewer_scope, "x@example.com", ["member"], & &1)
            )

      assert {:ok, _} = Invitations.invite(scope, "x@example.com", ["member"], & &1)
    end

    test "switching an app", %{scope: scope} do
      put_config(apps: [gst: [name: "GST"]])
      {:ok, _} = Apps.disable(scope, :gst)
      {:ok, _} = Apps.enable(scope, :gst)

      assert [%{metadata: %{"app" => "gst"}}] = events("app.disabled")
      assert [%{metadata: %{"app" => "gst"}}] = events("app.enabled")
    end

    test "changed settings, naming the fields but not the values", %{scope: scope} do
      {:ok, _} = Workspaces.update_workspace(scope, %{name: "Renamed Co"})

      assert [%{metadata: %{"changed" => ["name"]}, actor_id: actor}] =
               events("workspace.updated")

      assert actor == scope.user.id
    end

    test "a refused settings change is not recorded", %{workspace: workspace} do
      viewer = add(workspace, ["viewer"])

      {:error, :forbidden} =
        Workspaces.update_workspace(workspace_scope(viewer, workspace), %{name: "x"})

      assert events("workspace.updated") == []
    end

    test "signing in, with the address", %{owner: owner} do
      conn =
        Plug.Test.conn(:get, "/")
        |> Map.put(:remote_ip, {10, 1, 2, 3})
        |> Plug.Test.init_test_session(%{})
        |> Auth.create_session(owner)

      assert conn.halted == false
      assert [%{actor_id: id, ip: "10.1.2.3"}] = events("user.signed_in")
      assert id == owner.id
    end
  end

  describe "client_ip/1" do
    test "reads a connection, peer data and an IPv6 address" do
      assert Auth.client_ip(%Plug.Conn{remote_ip: {127, 0, 0, 1}}) == "127.0.0.1"
      assert Auth.client_ip(%{address: {192, 168, 0, 9}, port: 1}) == "192.168.0.9"
      assert Auth.client_ip(%Plug.Conn{remote_ip: {0, 0, 0, 0, 0, 0, 0, 1}}) == "::1"
      assert Auth.client_ip(nil) == nil
      assert Auth.client_ip(%{address: nil}) == nil
    end
  end

  describe "under row-level security" do
    setup do
      put_config(rls: [enabled: true])
      :ok
    end

    defp as_app_role, do: TestRepo.query!("SET LOCAL ROLE #{Dwarpal.Migration.app_role()}")

    test "a workspace reads only its own events, and none without a workspace", %{
      workspace: workspace,
      owner: owner
    } do
      other = workspace_fixture(confirmed_user_fixture(), %{slug: "other-audit"})
      Audit.log("mine", workspace: workspace)
      Audit.log("theirs", workspace: other)
      Audit.log("account.only", actor: owner)
      as_app_role()

      assert TestRepo.all(Event) == []

      assert {:ok, [%{action: "mine"}]} =
               Tenant.transaction(workspace.id, fn ->
                 TestRepo.all(
                   from e in Event, where: e.action in ["mine", "theirs", "account.only"]
                 )
               end)

      assert {:ok, [%{action: "theirs"}]} =
               Tenant.transaction(other.id, fn ->
                 TestRepo.all(
                   from e in Event, where: e.action in ["mine", "theirs", "account.only"]
                 )
               end)
    end

    test "a workspace cannot write an event for another", %{workspace: workspace} do
      other = workspace_fixture(confirmed_user_fixture(), %{slug: "other-write-audit"})
      as_app_role()

      assert_raise Postgrex.Error, ~r/row-level security/, fn ->
        Tenant.transaction(workspace.id, fn ->
          TestRepo.insert!(%Event{action: "forged", workspace_id: other.id})
        end)
      end
    end

    test "logging and listing work as the app role", %{scope: scope, owner: owner} do
      as_app_role()
      Audit.log("as.app", workspace: scope.workspace, actor: owner)
      Audit.log("account.event", actor: owner)

      assert [%{action: "as.app"}] = Audit.list(scope, action: "as.app")
      assert Audit.prune(1) == 0
    end
  end

  describe "telemetry" do
    test "a denied permission is reported, with the permission and who", %{workspace: workspace} do
      capture([[:permission, :denied]])
      viewer = add(workspace, ["viewer"])
      scope = workspace_scope(viewer, workspace)

      assert_raise Dwarpal.ForbiddenError, fn -> Dwarpal.authorize!(scope, "settings:edit") end

      assert_raise Dwarpal.ForbiddenError, fn ->
        Dwarpal.platform_authorize!(scope, "platform_users:read")
      end

      assert_received {:telemetry, [:permission, :denied], %{count: 1},
                       %{permission: "settings:edit", user_id: uid, workspace_id: wid}}

      assert {uid, wid} == {viewer.id, workspace.id}

      assert_received {:telemetry, [:permission, :denied], _,
                       %{permission: "platform_users:read"}}
    end

    test "a denied permission with a user and no workspace reports the user only", %{} do
      capture([[:permission, :denied]])
      scope = Scope.for_user(%{id: "u-1", platform_roles: []})
      assert_raise Dwarpal.ForbiddenError, fn -> Dwarpal.authorize!(scope, "x:y") end

      assert_received {:telemetry, [:permission, :denied], _,
                       %{user_id: "u-1", workspace_id: nil}}
    end

    test "a denied permission from an anonymous scope has no user", %{} do
      capture([[:permission, :denied]])
      assert_raise Dwarpal.ForbiddenError, fn -> Dwarpal.authorize!(Scope.new(), "x:y") end
      assert_received {:telemetry, [:permission, :denied], _, %{user_id: nil, workspace_id: nil}}
    end

    test "a permission that is held reports nothing", %{scope: scope} do
      capture([[:permission, :denied]])
      assert :ok = Dwarpal.authorize!(scope, "settings:edit")
      refute_received {:telemetry, _, _, _}
    end

    test "resolving a workspace reports the result and how long it took", %{
      owner: owner,
      workspace: workspace
    } do
      capture([[:tenant, :resolved]])

      {:ok, _} = Workspaces.load_scope(owner, "audit-co")
      :error = Workspaces.load_scope(owner, "no-such-workspace")

      assert_received {:telemetry, [:tenant, :resolved], %{duration: duration},
                       %{result: :ok, workspace_id: id}}

      assert is_integer(duration) and duration >= 0
      assert id == workspace.id

      assert_received {:telemetry, [:tenant, :resolved], _,
                       %{result: :not_found, workspace_id: nil}}
    end

    test "an old slug reports a redirect", %{owner: owner, scope: scope} do
      {:ok, _} = Workspaces.update_workspace(scope, %{slug: "audit-co-new"})
      capture([[:tenant, :resolved]])

      assert {:redirect, "audit-co-new"} = Workspaces.load_scope(owner, "audit-co")
      assert_received {:telemetry, [:tenant, :resolved], _, %{result: :redirect}}
    end

    test "sign-in success is reported", %{owner: owner} do
      capture([[:sign_in, :success]])

      Plug.Test.conn(:get, "/")
      |> Map.put(:remote_ip, {10, 9, 8, 7})
      |> Plug.Test.init_test_session(%{})
      |> Auth.create_session(owner)

      assert_received {:telemetry, [:sign_in, :success], %{count: 1},
                       %{user_id: id, ip: "10.9.8.7"}}

      assert id == owner.id
    end
  end

  describe "runtime toggles via Dwarpal.Settings" do
    test "a runtime override of audit.enabled stops logging", %{
      owner: owner,
      workspace: workspace
    } do
      assert {:ok, false} = Settings.put("audit.enabled", false)

      assert :ok = Audit.log("custom.off", workspace: workspace, actor: owner)
      assert events("custom.off") == []

      assert {:ok, true} = Settings.put("audit.enabled", true)
      assert :ok = Audit.log("custom.on", workspace: workspace, actor: owner)
      assert [_event] = events("custom.on")
    end

    test "a runtime override of audit.store_ip drops the address", %{
      owner: owner,
      workspace: workspace
    } do
      assert {:ok, false} = Settings.put("audit.store_ip", false)

      assert :ok = Audit.log("custom.noip", workspace: workspace, actor: owner, ip: "1.2.3.4")
      assert [%{ip: nil}] = events("custom.noip")
    end
  end
end
