defmodule HostAppWeb.MembersLiveTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias Dwarpal.{Invitations, Members, Workspaces}

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme Traders", slug: "team-co"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp add(workspace, roles) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user, roles)
    user
  end

  describe "members page" do
    test "lists members with their roles", %{conn: conn, owner: owner, workspace: workspace} do
      member = add(workspace, ["viewer"])
      {:ok, lv, html} = conn |> log_in_user(owner) |> live(~p"/w/team-co/members")

      assert has_element?(lv, "#member_#{owner.id}")
      assert has_element?(lv, "#member_#{member.id}")
      assert html =~ member.email
    end

    test "a non-member cannot open it", %{conn: conn} do
      stranger = confirmed_user_fixture()

      # Shown as a 404, so the page does not reveal that the workspace exists.
      assert_raise Dwarpal.Workspaces.NotFoundError, fn ->
        conn |> log_in_user(stranger) |> live(~p"/w/team-co/members")
      end
    end

    test "an owner changes someone's roles", %{conn: conn, owner: owner, workspace: workspace} do
      member = add(workspace, ["viewer"])
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/members")

      lv |> element("#member_actions_#{member.id} button", "Change roles") |> render_click()

      lv
      |> form("#roles_form", %{"roles" => ["manager", "viewer"]})
      |> render_submit()

      assert render(lv) =~ "Roles saved."

      assert Workspaces.get_membership(member, workspace).roles |> Enum.sort() == [
               "manager",
               "viewer"
             ]
    end

    test "saving with no role is refused", %{conn: conn, owner: owner, workspace: workspace} do
      member = add(workspace, ["viewer"])
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/members")

      lv |> element("#member_actions_#{member.id} button", "Change roles") |> render_click()
      html = lv |> form("#roles_form") |> render_submit(%{"roles" => []})

      assert html =~ "at least one role"
      assert Workspaces.get_membership(member, workspace).roles == ["viewer"]
    end

    test "an owner removes a member", %{conn: conn, owner: owner, workspace: workspace} do
      member = add(workspace, ["member"])
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/members")

      lv |> element("#member_actions_#{member.id} button", "Remove") |> render_click()

      assert render(lv) =~ "Member removed."
      refute has_element?(lv, "#member_#{member.id}")
      refute Workspaces.get_membership(member, workspace)
    end

    test "an owner transfers ownership and steps down", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      member = add(workspace, ["member"])
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/members")

      lv |> element("#member_actions_#{member.id} button", "Make owner") |> render_click()

      assert render(lv) =~ "Ownership transferred."
      assert "owner" in Workspaces.get_membership(member, workspace).roles
      # The outgoing owner stepped down to the most privileged non-owner role.
      refute "owner" in Workspaces.get_membership(owner, workspace).roles
      assert "admin" in Workspaces.get_membership(owner, workspace).roles
    end

    test "Make owner is hidden from a non-owner manager and for existing owners", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      admin = add(workspace, ["admin"])
      {:ok, lv, _} = conn |> log_in_user(admin) |> live(~p"/w/team-co/members")

      # An admin manages members but is not an owner, so cannot hand ownership over.
      refute has_element?(lv, "button", "Make owner")

      # An owner sees no "Make owner" on a fellow owner's row (already an owner).
      co_owner = add(workspace, ["owner"])
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/members")
      refute has_element?(lv, "#member_actions_#{co_owner.id} button", "Make owner")
      assert has_element?(lv, "#member_actions_#{co_owner.id} button", "Change roles")
    end

    test "someone without members:manage sees no management controls", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      viewer = add(workspace, ["viewer"])
      {:ok, lv, _} = conn |> log_in_user(viewer) |> live(~p"/w/team-co/members")

      assert has_element?(lv, "#member_#{owner.id}")
      refute has_element?(lv, "button", "Change roles")
      refute has_element?(lv, "button", "Remove")
      refute has_element?(lv, "#invitations_link")
    end

    test "a member can leave", %{conn: conn, workspace: workspace} do
      member = add(workspace, ["member"])
      {:ok, lv, _} = conn |> log_in_user(member) |> live(~p"/w/team-co/members")

      lv |> element("#leave_workspace") |> render_click()

      assert_redirect(lv, ~p"/workspaces")
      refute Workspaces.get_membership(member, workspace)
    end

    test "the last owner cannot leave", %{conn: conn, owner: owner, workspace: workspace} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/members")

      html = lv |> element("#leave_workspace") |> render_click()

      assert html =~ "at least one owner"
      assert Workspaces.get_membership(owner, workspace)
    end

    test "an admin cannot tick roles beyond their own", %{conn: conn, workspace: workspace} do
      admin = add(workspace, ["admin"])
      member = add(workspace, ["viewer"])
      {:ok, lv, _} = conn |> log_in_user(admin) |> live(~p"/w/team-co/members")

      lv |> element("#member_actions_#{member.id} button", "Change roles") |> render_click()

      assert has_element?(lv, "#roles_form input[value=owner][disabled]")
      assert has_element?(lv, "#roles_form input[value=viewer]:not([disabled])")
    end
  end

  describe "list filters" do
    test "members: role filter, search, chips and paging live in the address", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      viewers = for _ <- 1..12, do: add(workspace, ["viewer"])
      admin = add(workspace, ["admin"])
      conn = log_in_user(conn, owner)

      {:ok, lv, _} = live(conn, ~p"/w/team-co/members?role[]=viewer")
      assert has_element?(lv, "#applied_filters", "viewer")
      assert render(lv) =~ "Showing 1 to 10 of 12"
      refute has_element?(lv, "#member_#{admin.id}")

      # One value off the chip drops the whole filter here, as it was the only one.
      lv |> element("#applied_filters button[aria-label^='Remove all']") |> render_click()
      assert_patched(lv, ~p"/w/team-co/members")
      assert render(lv) =~ "Showing 1 to 10 of 14"

      {:ok, lv, _} = live(conn, ~p"/w/team-co/members?page=2")
      assert render(lv) =~ "Showing 11 to 14 of 14"
      assert length(viewers) == 12

      {:ok, lv, _} = live(conn, ~p"/w/team-co/members?q=#{admin.email}")
      assert has_element?(lv, "#member_#{admin.id}")
      assert render(lv) =~ "1 member"
    end

    test "invitations: status filter and search", %{conn: conn, owner: owner, scope: scope} do
      {:ok, _} = Invitations.invite(scope, "alpha@example.com", ["member"], &"http://x/#{&1}")
      {:ok, _} = Invitations.invite(scope, "beta@example.com", ["viewer"], &"http://x/#{&1}")
      conn = log_in_user(conn, owner)

      {:ok, lv, _} = live(conn, ~p"/w/team-co/invitations?q=alpha")
      assert render(lv) =~ "alpha@example.com"
      refute render(lv) =~ "beta@example.com"

      {:ok, lv, _} = live(conn, ~p"/w/team-co/invitations?role[]=viewer")
      refute render(lv) =~ "alpha@example.com"
      assert has_element?(lv, "#applied_filters", "viewer")

      {:ok, lv, _} = live(conn, ~p"/w/team-co/invitations?status[]=expired")
      assert has_element?(lv, "#no_invitations")
    end
  end

  describe "invitations page" do
    test "needs members:manage", %{conn: conn, workspace: workspace} do
      viewer = add(workspace, ["viewer"])

      assert_raise Dwarpal.ForbiddenError, fn ->
        conn |> log_in_user(viewer) |> live(~p"/w/team-co/invitations")
      end
    end

    test "sends an invitation and lists it", %{conn: conn, owner: owner} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/invitations")
      assert has_element?(lv, "#no_invitations")

      html =
        lv
        |> form("#invite_form", %{"email" => "New@Example.com", "roles" => ["member"]})
        |> render_submit()

      assert html =~ "Invitation sent to New@Example.com"
      assert html =~ "new@example.com"
      refute has_element?(lv, "#no_invitations")
    end

    test "rejects a bad address and someone already in", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      member = add(workspace, ["member"])
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/invitations")

      assert lv
             |> form("#invite_form", %{"email" => "nope@", "roles" => ["member"]})
             |> render_submit() =~
               "valid email"

      assert lv
             |> form("#invite_form", %{"email" => member.email, "roles" => ["member"]})
             |> render_submit() =~
               "already in this workspace"

      assert lv
             |> form("#invite_form")
             |> render_submit(%{"email" => "a@example.com", "roles" => []}) =~
               "at least one role"
    end

    test "bulk invites from CSV and reports per row", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      member = add(workspace, ["member"])
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/invitations")

      csv = "new1@example.com,member\n#{member.email},member\nnope@,member\n"
      lv |> form("#bulk_invite_form", %{"csv" => csv}) |> render_submit()

      assert has_element?(lv, "#bulk_sent", "Sent 1 invitation")
      assert has_element?(lv, "#bulk_failures", "already")
      assert has_element?(lv, "#bulk_failures", "valid email")
      # The sent invitation now shows in the open list.
      assert render(lv) =~ "new1@example.com"
      refute has_element?(lv, "#no_invitations")
    end

    test "resends and revokes", %{conn: conn, owner: owner, scope: scope} do
      {:ok, invitation} = Invitations.invite(scope, "pending@example.com", ["member"], & &1)
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/invitations")

      assert lv
             |> element("#invitation_actions_#{invitation.id} button", "Resend")
             |> render_click() =~
               "sent again to pending@example.com"

      assert lv
             |> element("#invitation_actions_#{invitation.id} button", "Revoke")
             |> render_click() =~
               "Invitation cancelled."

      refute has_element?(lv, "#invitation_#{invitation.id}")
      assert has_element?(lv, "#no_invitations")
    end

    test "an invitation revoked elsewhere is reported", %{conn: conn, owner: owner, scope: scope} do
      {:ok, invitation} = Invitations.invite(scope, "gone@example.com", ["member"], & &1)
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/invitations")
      {:ok, _} = Invitations.revoke(scope, invitation.id)

      assert lv
             |> element("#invitation_actions_#{invitation.id} button", "Revoke")
             |> render_click() =~
               "no longer open"
    end

    test "a manager demoted while the page is open is sent away", %{
      conn: conn,
      scope: scope,
      workspace: workspace
    } do
      admin = add(workspace, ["admin"])
      {:ok, lv, _} = conn |> log_in_user(admin) |> live(~p"/w/team-co/invitations")

      {:ok, _} = Members.change_roles(scope, admin.id, ["viewer"])

      {path, _flash} = assert_redirect(lv)
      refute path =~ "/invitations"
    end

    test "shows seat usage and refuses an invite at the plan's seat limit (AP-03)", %{
      conn: conn,
      owner: owner,
      workspace: workspace
    } do
      # Owner is one member; a two-seat plan leaves one open seat.
      {:ok, _} = Dwarpal.Plans.put(workspace, seats: 2)
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/invitations")

      assert has_element?(lv, "#seat_usage", "1 / 2")

      html =
        lv
        |> form("#invite_form", %{"email" => "first@example.com", "roles" => ["member"]})
        |> render_submit()

      assert html =~ "Invitation sent"
      assert has_element?(lv, "#seat_usage", "2 / 2")

      assert lv
             |> form("#invite_form", %{"email" => "second@example.com", "roles" => ["member"]})
             |> render_submit() =~ "no seats left"
    end
  end

  describe "bulk invitations" do
    test "the report stays open so the failed rows can be read", %{conn: conn, owner: owner} do
      {:ok, lv, _} = conn |> log_in_user(owner) |> live(~p"/w/team-co/invitations")
      refute has_element?(lv, "details#bulk_invite[open]")

      lv |> form("#bulk_invite_form", %{"csv" => "nonsense,member"}) |> render_submit()

      assert has_element?(lv, "details#bulk_invite[open] #bulk_failures")
    end
  end

  describe "row actions" do
    test "an admin is not offered what would be refused on an owner",
         %{conn: conn, owner: owner, workspace: workspace} do
      admin = add(workspace, ["admin"])
      member = add(workspace, ["member"])
      {:ok, lv, _} = conn |> log_in_user(admin) |> live(~p"/w/team-co/members")

      assert has_element?(lv, "#member_actions_#{member.id} button", "Change roles")
      refute has_element?(lv, "#member_#{owner.id} button", "Change roles")
      refute has_element?(lv, "#member_#{owner.id} button", "Remove")
      refute has_element?(lv, "#member_menu_#{owner.id}", "Remove")
    end
  end
end
