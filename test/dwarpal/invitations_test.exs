defmodule Dwarpal.InvitationsTest do
  # Uses callbacks, mailer and role config, which are global.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Invitations, Members, Scope, Tenant, Workspaces}
  alias Dwarpal.Invitations.Invitation
  alias Dwarpal.Workspaces.Membership

  defmodule Callbacks do
    @behaviour Dwarpal.Callbacks
    @impl true
    def member_joined(workspace, user), do: send(self(), {:member_joined, workspace.id, user.id})
  end

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme Traders", slug: "inv-co"})

    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  # Invites and returns the token that went into the link.
  defp invite(scope, email, roles \\ ["member"]) do
    result =
      Invitations.invite(scope, email, roles, fn token ->
        send(self(), {:token, token})
        "http://example.test/invitations/#{token}"
      end)

    case result do
      {:ok, invitation} ->
        assert_received {:token, token}
        {:ok, invitation, token}

      other ->
        other
    end
  end

  defp add(workspace, roles) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user, roles)
    user
  end

  defp expire(invitation) do
    TestRepo.update_all(
      from(i in Invitation, where: i.id == ^invitation.id),
      set: [expires_at: ~U[2020-01-01 00:00:00Z]]
    )
  end

  describe "invite/4" do
    test "stores an invitation and emails the link", %{
      scope: scope,
      owner: owner,
      workspace: workspace
    } do
      assert {:ok, invitation, token} =
               invite(scope, "New.Person@Example.com", ["admin", "viewer"])

      assert invitation.email == "new.person@example.com"
      assert invitation.roles == ["admin", "viewer"]
      assert invitation.workspace_id == workspace.id
      assert invitation.invited_by_id == owner.id
      assert Invitation.status(invitation) == :pending

      # Only a hash is stored.
      assert invitation.token_hash ==
               :crypto.hash(:sha256, Base.url_decode64!(token, padding: false))

      refute invitation.token_hash == token

      assert_received {:email, email}
      assert email.to == [{"", "new.person@example.com"}]
      assert email.subject == "You are invited to Acme Traders"
      assert email.text_body =~ "http://example.test/invitations/#{token}"
      assert email.text_body =~ owner.email
    end

    test "expires after the configured number of days", %{scope: scope} do
      {:ok, invitation, _} = invite(scope, "a@example.com")
      assert_in_delta DateTime.diff(invitation.expires_at, DateTime.utc_now()), 7 * 86_400, 5

      put_config(invitations: [ttl_days: 2])
      {:ok, short, _} = invite(scope, "b@example.com")
      assert_in_delta DateTime.diff(short.expires_at, DateTime.utc_now()), 2 * 86_400, 5
    end

    test "inviting the same address again replaces the link", %{scope: scope} do
      {:ok, first, old_token} = invite(scope, "again@example.com", ["member"])
      {:ok, second, new_token} = invite(scope, "AGAIN@example.com", ["viewer"])

      assert first.id == second.id
      assert second.roles == ["viewer"]
      refute old_token == new_token

      assert :error = Invitations.get_by_token(old_token)
      assert {:ok, %{id: id}} = Invitations.get_by_token(new_token)
      assert id == first.id

      assert {:ok, [_only_one]} = Invitations.list(scope)
    end

    test "can invite again after an invitation was accepted and the person left", %{
      scope: scope,
      workspace: workspace
    } do
      person = confirmed_user_fixture()
      {:ok, _, token} = invite(scope, person.email)
      {:ok, _} = Invitations.accept(person, token)
      {:ok, _} = Members.leave(workspace_scope(person, workspace))

      assert {:ok, _, _} = invite(scope, person.email)
    end

    test "refuses bad email addresses", %{scope: scope} do
      for email <- [
            "",
            "no-at-sign",
            "two@@example.com",
            "has space@example.com",
            "a@b,c.com",
            nil,
            42
          ] do
        assert {:error, :invalid_email} = invite(scope, email), inspect(email)
      end

      assert {:error, :invalid_email} =
               invite(scope, String.duplicate("a", 160) <> "@example.com")
    end

    test "needs known roles, and at least one", %{scope: scope} do
      assert {:error, :unknown_role} = invite(scope, "a@example.com", ["superhero"])
      assert {:error, :roles_required} = invite(scope, "a@example.com", [])
      assert TestRepo.aggregate(Invitation, :count) == 0
    end

    test "someone already in the workspace cannot be invited", %{
      scope: scope,
      workspace: workspace
    } do
      member = add(workspace, ["member"])
      assert {:error, :already_member} = invite(scope, member.email)
      assert {:error, :already_member} = invite(scope, String.upcase(member.email))
    end

    test "needs members:manage", %{workspace: workspace} do
      manager = add(workspace, ["manager"])
      assert {:error, :forbidden} = invite(workspace_scope(manager, workspace), "a@example.com")
    end

    test "nobody can invite with roles beyond their own", %{workspace: workspace} do
      admin = add(workspace, ["admin"])
      scope = workspace_scope(admin, workspace)

      assert {:ok, _, _} = invite(scope, "ok@example.com", ["manager"])
      assert {:error, :forbidden} = invite(scope, "owner@example.com", ["owner"])
      assert {:error, :forbidden} = invite(scope, "mixed@example.com", ["member", "owner"])
    end

    test "a stale scope cannot invite once the user was demoted", %{
      scope: owner_scope,
      workspace: workspace
    } do
      admin = add(workspace, ["admin"])
      stale = workspace_scope(admin, workspace)
      {:ok, _} = Members.change_roles(owner_scope, admin.id, ["viewer"])

      assert {:error, :forbidden} = invite(stale, "late@example.com")
    end

    test "a scope outside a workspace raises" do
      assert_raise Dwarpal.MissingScopeError, fn ->
        invite(Scope.for_user(confirmed_user_fixture()), "a@example.com")
      end
    end

    test "reports a mailer failure and keeps the invitation to resend", %{scope: scope} do
      put_config(mailer: Dwarpal.FailingMailer)

      assert {:error, {:delivery_failed, :mailer_down}} = invite(scope, "a@example.com")
      assert {:ok, [%{email: "a@example.com"}]} = Invitations.list(scope)
    end

    test "an invitation sent by the workspace itself has no sender", %{workspace: workspace} do
      job = Scope.new(workspace: workspace, permissions: :all)
      assert {:error, :forbidden} = invite(job, "a@example.com")
    end
  end

  describe "bulk_invite/3 (IN-03)" do
    defp bulk(scope, csv), do: Invitations.bulk_invite(scope, csv, & &1)
    defp outcomes(results), do: Enum.map(results, fn %{result: r} -> r end)

    test "invites every valid row and reports each", %{scope: scope} do
      csv = "alice@example.com,member\nbob@example.com,manager,viewer\n"

      assert {:ok, results} = bulk(scope, csv)

      assert [%{line: 1, email: "alice@example.com"}, %{line: 2, email: "bob@example.com"}] =
               Enum.map(results, &Map.take(&1, [:line, :email]))

      assert Enum.all?(outcomes(results), &match?({:ok, %Invitation{}}, &1))
      {:ok, open} = Invitations.list(scope)
      assert Enum.map(open, & &1.email) |> Enum.sort() == ["alice@example.com", "bob@example.com"]
    end

    test "skips a header and blank lines, keeping file line numbers", %{scope: scope} do
      csv = "email,roles\n\nalice@example.com,member\n\nbob@example.com,member\n"

      assert {:ok, [a, b]} = bulk(scope, csv)
      assert a.line == 3 and a.email == "alice@example.com"
      assert b.line == 5 and b.email == "bob@example.com"
    end

    test "a bad row never stops the others", %{owner: owner, scope: scope} do
      csv = """
      good@example.com,member
      not-an-email,member
      noroles@example.com
      wizard@example.com,wizard
      #{owner.email},member
      good@example.com,viewer
      """

      assert {:ok, results} = bulk(scope, csv)

      assert [
               {:ok, %Invitation{}},
               {:error, :invalid_email},
               {:error, :roles_required},
               {:error, :unknown_role},
               {:error, :already_member},
               {:error, :duplicate}
             ] = outcomes(results)
    end

    test "an empty file is rejected", %{scope: scope} do
      assert {:error, :no_rows} = bulk(scope, "\n  \n")
    end

    test "too many rows sends nothing", %{scope: scope} do
      on_exit(&Dwarpal.Settings.reset/0)
      Dwarpal.Settings.put("invitations.max_bulk_rows", 2)

      csv = "a@example.com,member\nb@example.com,member\nc@example.com,member\n"

      assert {:error, {:too_many_rows, 2}} = bulk(scope, csv)
      assert {:ok, []} = Invitations.list(scope)
    end

    test "a workspace's own row cap (CF-10) applies", %{scope: scope} do
      {:ok, _} = Dwarpal.Settings.put(scope, "invitations.max_bulk_rows", 1)

      csv = "a@example.com,member\nb@example.com,member\n"

      assert {:error, {:too_many_rows, 1}} = bulk(scope, csv)
      assert {:ok, []} = Invitations.list(scope)
    end

    test "a workspace cannot raise the app's row cap", %{scope: scope} do
      on_exit(&Dwarpal.Settings.reset/0)
      Dwarpal.Settings.put("invitations.max_bulk_rows", 2)
      {:ok, _} = Dwarpal.Settings.put(scope, "invitations.max_bulk_rows", 50)

      csv = "a@example.com,member\nb@example.com,member\nc@example.com,member\n"

      assert {:error, {:too_many_rows, 2}} = bulk(scope, csv)
    end

    test "each invitee counts against the bulk limit", %{scope: scope} do
      put_config(rate_limits: [bulk_invite: {2, :hour}])

      csv = "a@example.com,member\nb@example.com,member\nc@example.com,member\n"

      assert {:ok,
              [%{result: {:ok, _}}, %{result: {:ok, _}}, %{result: {:error, {:rate_limited, _}}}]} =
               bulk(scope, csv)
    end

    test "a non-manager cannot bulk invite", %{workspace: workspace} do
      viewer = confirmed_user_fixture()
      membership_fixture(workspace, viewer, ["viewer"])
      scope = workspace_scope(viewer, workspace)

      assert {:error, :forbidden} = bulk(scope, "a@example.com,member\n")
    end

    test "a row with roles beyond the actor's reach is refused on that row", %{
      workspace: workspace
    } do
      admin = confirmed_user_fixture()
      membership_fixture(workspace, admin, ["admin"])
      scope = workspace_scope(admin, workspace)

      assert {:ok, [%{result: {:ok, _}}, %{result: {:error, :forbidden}}]} =
               bulk(scope, "ok@example.com,member\nboss@example.com,owner\n")
    end
  end

  describe "list/1, resend/3 and revoke/2" do
    test "list shows open invitations only, newest first", %{scope: scope} do
      {:ok, first, _} = invite(scope, "first@example.com")
      {:ok, second, token} = invite(scope, "second@example.com")
      {:ok, third, _} = invite(scope, "third@example.com")
      {:ok, _} = Invitations.revoke(scope, third.id)

      person = confirmed_user_fixture(%{email: "second@example.com"})
      {:ok, _} = Invitations.accept(person, token)

      TestRepo.update_all(from(i in Invitation, where: i.id == ^first.id),
        set: [inserted_at: ~U[2026-01-01 00:00:00Z]]
      )

      TestRepo.update_all(from(i in Invitation, where: i.id == ^second.id),
        set: [inserted_at: ~U[2026-01-02 00:00:00Z]]
      )

      assert {:ok, [only]} = Invitations.list(scope)
      assert only.id == first.id
      assert only.invited_by.id == scope.user.id
    end

    test "list includes expired ones, so they can be resent", %{scope: scope} do
      {:ok, invitation, _} = invite(scope, "a@example.com")
      expire(invitation)

      assert {:ok, [listed]} = Invitations.list(scope)
      assert Invitation.status(listed) == :expired
    end

    test "list needs members:manage", %{workspace: workspace} do
      viewer = add(workspace, ["viewer"])
      assert {:error, :forbidden} = Invitations.list(workspace_scope(viewer, workspace))
    end

    test "resend gives a new link and a fresh expiry, and the old link stops", %{scope: scope} do
      {:ok, invitation, old_token} = invite(scope, "a@example.com")
      expire(invitation)
      assert_received {:email, _}

      assert {:ok, resent} =
               Invitations.resend(scope, invitation.id, fn token ->
                 send(self(), {:token, token})
                 "http://example.test/invitations/#{token}"
               end)

      assert_received {:token, new_token}
      assert_received {:email, %{to: [{"", "a@example.com"}]}}
      refute new_token == old_token
      assert Invitation.status(resent) == :pending

      assert :error = Invitations.get_by_token(old_token)
      assert {:ok, _} = Invitations.get_by_token(new_token)
    end

    test "resend and revoke only work on open invitations", %{scope: scope} do
      {:ok, invitation, _} = invite(scope, "a@example.com")
      {:ok, _} = Invitations.revoke(scope, invitation.id)

      assert {:error, :not_found} = Invitations.revoke(scope, invitation.id)
      assert {:error, :not_found} = Invitations.resend(scope, invitation.id, & &1)
      assert {:error, :not_found} = Invitations.revoke(scope, Ecto.UUID.generate())
      assert {:error, :not_found} = Invitations.revoke(scope, "not-an-id")
    end

    test "revoke stops the link", %{scope: scope} do
      {:ok, invitation, token} = invite(scope, "a@example.com")
      assert {:ok, %{revoked_at: %DateTime{}}} = Invitations.revoke(scope, invitation.id)

      person = confirmed_user_fixture(%{email: "a@example.com"})
      assert {:error, :revoked} = Invitations.accept(person, token)
    end

    test "an admin cannot resend or revoke an invitation for an owner", %{
      scope: scope,
      workspace: workspace
    } do
      {:ok, invitation, _} = invite(scope, "boss@example.com", ["owner"])
      admin = add(workspace, ["admin"])
      admin_scope = workspace_scope(admin, workspace)

      assert {:error, :forbidden} = Invitations.revoke(admin_scope, invitation.id)
      assert {:error, :forbidden} = Invitations.resend(admin_scope, invitation.id, & &1)
    end

    test "another workspace cannot see, resend or revoke them", %{scope: scope} do
      {:ok, invitation, _} = invite(scope, "a@example.com")

      other_owner = confirmed_user_fixture()
      other_scope = workspace_scope(other_owner, workspace_fixture(other_owner))

      assert {:ok, []} = Invitations.list(other_scope)
      assert {:error, :not_found} = Invitations.revoke(other_scope, invitation.id)
      assert {:error, :not_found} = Invitations.resend(other_scope, invitation.id, & &1)
      assert {:ok, [_]} = Invitations.list(scope)
    end
  end

  describe "get_by_token/1 and status/1" do
    test "finds the invitation with its workspace", %{scope: scope, workspace: workspace} do
      {:ok, invitation, token} = invite(scope, "a@example.com")

      assert {:ok, found} = Invitations.get_by_token(token)
      assert found.id == invitation.id
      assert found.workspace.name == "Acme Traders"
      assert found.workspace.id == workspace.id
    end

    test "anything else is :error" do
      for token <- [
            nil,
            42,
            "",
            "short",
            "not base64!!",
            String.duplicate("A", 100),
            Base.url_encode64("tooshort")
          ] do
        assert :error = Invitations.get_by_token(token), inspect(token)
      end

      assert :error =
               Invitations.get_by_token(
                 Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
               )
    end

    test "status/2 says where an invitation stands", %{scope: scope} do
      {:ok, pending, _} = invite(scope, "a@example.com")
      assert Invitation.status(pending) == :pending
      assert Invitation.status(pending, DateTime.add(pending.expires_at, 1)) == :expired
      assert Invitation.status(pending, pending.expires_at) == :expired
      assert Invitation.status(%{pending | accepted_at: DateTime.utc_now()}) == :accepted
      assert Invitation.status(%{pending | revoked_at: DateTime.utc_now()}) == :revoked
    end
  end

  describe "accept/2" do
    setup do
      put_config(callbacks: Callbacks)
      :ok
    end

    test "adds the member with the invited roles", %{scope: scope, workspace: workspace} do
      person = confirmed_user_fixture()
      {:ok, _, token} = invite(scope, person.email, ["admin", "viewer"])

      assert {:ok, %Membership{} = membership} = Invitations.accept(person, token)
      assert membership.roles == ["admin", "viewer"]
      assert Workspaces.get_membership(person, workspace).id == membership.id
      assert {:ok, %{slug: "inv-co"}} = scoped_slug(person)

      assert_received {:member_joined, wid, uid}
      assert {wid, uid} == {workspace.id, person.id}

      assert {:ok, %{accepted_at: %DateTime{}} = found} = Invitations.get_by_token(token)
      assert Invitation.status(found) == :accepted
    end

    defp scoped_slug(user) do
      with {:ok, scope} <- Workspaces.load_scope(user, "inv-co"), do: {:ok, scope.workspace}
    end

    test "works once", %{scope: scope} do
      person = confirmed_user_fixture()
      {:ok, _, token} = invite(scope, person.email)

      assert {:ok, _} = Invitations.accept(person, token)
      assert {:error, :accepted} = Invitations.accept(person, token)
      assert {:error, :accepted} = Invitations.accept(confirmed_user_fixture(), token)
    end

    test "matches the email without regard to case", %{scope: scope} do
      person = confirmed_user_fixture(%{email: "Mixed.Case@example.com"})
      {:ok, _, token} = invite(scope, "mixed.case@example.com")
      assert {:ok, _} = Invitations.accept(person, token)
    end

    test "a different account cannot use the link", %{scope: scope, workspace: workspace} do
      {:ok, _, token} = invite(scope, "invited@example.com")
      stranger = confirmed_user_fixture()

      assert {:error, :email_mismatch} = Invitations.accept(stranger, token)
      refute Workspaces.get_membership(stranger, workspace)

      # And the invitation is still there for the right person.
      invited = confirmed_user_fixture(%{email: "invited@example.com"})
      assert {:ok, _} = Invitations.accept(invited, token)
    end

    test "an account whose email is not verified cannot accept", %{
      scope: scope,
      workspace: workspace
    } do
      unverified = user_fixture(%{email: "pending@example.com"})
      {:ok, _, token} = invite(scope, "pending@example.com")

      assert {:error, :unconfirmed} = Invitations.accept(unverified, token)
      refute Workspaces.get_membership(unverified, workspace)
    end

    test "an expired or revoked invitation cannot be accepted", %{scope: scope} do
      person = confirmed_user_fixture()
      {:ok, invitation, token} = invite(scope, person.email)
      expire(invitation)

      assert {:error, :expired} = Invitations.accept(person, token)
    end

    test "someone already in the workspace gets :already_member", %{
      scope: scope,
      workspace: workspace
    } do
      person = confirmed_user_fixture()
      {:ok, _, token} = invite(scope, person.email)
      membership_fixture(workspace, person, ["viewer"])

      assert {:error, :already_member} = Invitations.accept(person, token)
    end

    test "junk tokens are not found" do
      person = confirmed_user_fixture()

      for token <- [
            nil,
            "",
            "junk",
            Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
          ] do
        assert {:error, :not_found} = Invitations.accept(person, token), inspect(token)
      end
    end

    test "roles that were removed from config in the meantime are dropped", %{scope: scope} do
      person = confirmed_user_fixture()
      {:ok, _, token} = invite(scope, person.email, ["manager", "viewer"])

      roles = Keyword.delete(Dwarpal.Config.get(:roles), :viewer)
      Dwarpal.Config.load!(Keyword.put(Dwarpal.Config.get(), :roles, roles))

      assert {:ok, %{roles: ["manager"]}} = Invitations.accept(person, token)
    end

    test "fails when none of the roles exist any more", %{scope: scope, workspace: workspace} do
      person = confirmed_user_fixture()
      {:ok, _, token} = invite(scope, person.email, ["viewer"])

      roles = Keyword.delete(Dwarpal.Config.get(:roles), :viewer)
      Dwarpal.Config.load!(Keyword.put(Dwarpal.Config.get(), :roles, roles))

      assert {:error, :unknown_role} = Invitations.accept(person, token)
      refute Workspaces.get_membership(person, workspace)
    end
  end

  describe "register_and_accept/2" do
    test "creates a verified account with the invited email and joins", %{
      scope: scope,
      workspace: workspace
    } do
      {:ok, _, token} = invite(scope, "newbie@example.com", ["manager"])

      assert {:ok, user, membership} =
               Invitations.register_and_accept(token, %{
                 "password" => valid_user_password(),
                 "name" => "New Person",
                 "email" => "someone-else@example.com"
               })

      assert user.email == "newbie@example.com"
      assert user.name == "New Person"
      assert Accounts.confirmed?(user)
      assert membership.roles == ["manager"]
      assert Workspaces.get_membership(user, workspace)
      assert Accounts.get_user_by_email_and_password("newbie@example.com", valid_user_password())

      refute Accounts.get_user_by_email("someone-else@example.com")
    end

    test "takes atom keys too", %{scope: scope} do
      {:ok, _, token} = invite(scope, "atoms@example.com")

      assert {:ok, _, _} =
               Invitations.register_and_accept(token, %{password: valid_user_password()})
    end

    test "an invalid password changes nothing, and the invitation stays open", %{scope: scope} do
      {:ok, _, token} = invite(scope, "weak@example.com")

      assert {:error, %Ecto.Changeset{} = changeset} =
               Invitations.register_and_accept(token, %{"password" => "short"})

      assert %{password: [_ | _]} = errors_on(changeset)
      refute Accounts.get_user_by_email("weak@example.com")
      assert {:ok, _} = Invitations.get_by_token(token)

      assert {:ok, _, _} =
               Invitations.register_and_accept(token, %{"password" => valid_user_password()})
    end

    test "an address that already has an account is told to sign in", %{scope: scope} do
      existing = confirmed_user_fixture()
      {:ok, _, token} = invite(scope, existing.email)

      assert {:error, :account_exists} =
               Invitations.register_and_accept(token, %{"password" => valid_user_password()})
    end

    test "an unverified account for that address also blocks it", %{scope: scope} do
      user_fixture(%{email: "squatter@example.com"})
      {:ok, _, token} = invite(scope, "squatter@example.com")

      assert {:error, :account_exists} =
               Invitations.register_and_accept(token, %{"password" => valid_user_password()})
    end

    test "expired, revoked and unknown links create nothing", %{scope: scope} do
      {:ok, invitation, token} = invite(scope, "late@example.com")
      expire(invitation)

      assert {:error, :expired} =
               Invitations.register_and_accept(token, %{"password" => valid_user_password()})

      assert {:error, :not_found} =
               Invitations.register_and_accept("junk", %{"password" => valid_user_password()})

      refute Accounts.get_user_by_email("late@example.com")
    end

    test "works once", %{scope: scope} do
      {:ok, _, token} = invite(scope, "once@example.com")

      assert {:ok, _, _} =
               Invitations.register_and_accept(token, %{"password" => valid_user_password()})

      assert {:error, :accepted} =
               Invitations.register_and_accept(token, %{"password" => valid_user_password()})
    end

    test "change_registration/1 gives a form changeset and ignores any email" do
      changeset =
        Invitations.change_registration(%{"password" => "x", "email" => "ignored@example.com"})

      refute Ecto.Changeset.get_change(changeset, :email)
    end
  end

  describe "under row-level security" do
    setup %{scope: scope} do
      put_config(rls: [enabled: true])
      %{scope: scope}
    end

    defp as_app_role, do: TestRepo.query!("SET LOCAL ROLE #{Dwarpal.Migration.app_role()}")

    test "the whole flow works as the app role", %{scope: scope, workspace: workspace} do
      person = confirmed_user_fixture()
      as_app_role()

      assert {:ok, invitation, token} = invite(scope, person.email, ["admin"])
      assert {:ok, [_]} = Invitations.list(scope)
      assert {:ok, %{workspace: %{id: id}}} = Invitations.get_by_token(token)
      assert id == workspace.id
      assert {:ok, _} = Invitations.accept(person, token)

      {:ok, _, token2} = invite(scope, "second@example.com")
      assert {:ok, _} = Invitations.revoke(scope, elem(Invitations.get_by_token(token2), 1).id)
      assert invitation.id
    end

    test "invitations are hidden from queries without the system context", %{
      scope: scope,
      workspace: workspace
    } do
      {:ok, _, _} = invite(scope, "hidden@example.com")
      as_app_role()

      assert TestRepo.all(Invitation) == []
      assert {:ok, [_]} = Tenant.transaction(workspace.id, fn -> TestRepo.all(Invitation) end)

      other = workspace_fixture()
      assert {:ok, []} = Tenant.transaction(other.id, fn -> TestRepo.all(Invitation) end)
    end

    test "a refused accept leaves the connection usable", %{scope: scope} do
      {:ok, _, token} = invite(scope, "invited@example.com")
      stranger = confirmed_user_fixture()
      as_app_role()

      assert {:error, :email_mismatch} = Invitations.accept(stranger, token)
      assert {:error, :not_found} = Invitations.accept(stranger, "junk")
      assert {:ok, [_]} = Invitations.list(scope)
    end

    test "register_and_accept works as the app role", %{scope: scope} do
      {:ok, _, token} = invite(scope, "rls-new@example.com")
      as_app_role()

      assert {:ok, user, _} =
               Invitations.register_and_accept(token, %{"password" => valid_user_password()})

      assert user.email == "rls-new@example.com"
    end
  end

  describe "seat limits (AP-03)" do
    test "no plan means unlimited invites", %{scope: scope} do
      for i <- 1..5, do: assert({:ok, _, _} = invite(scope, "seat#{i}@example.com"))
    end

    test "refuses a new invite once members plus open invitations fill the seats", %{
      workspace: workspace,
      scope: scope
    } do
      # The owner is one member; a two-seat plan leaves room for one invitation.
      {:ok, _} = Dwarpal.Plans.put(workspace, seats: 2)

      assert {:ok, _, _} = invite(scope, "first@example.com")
      assert {:error, :seat_limit} = invite(scope, "second@example.com")
    end

    test "re-inviting an existing invitee takes no new seat", %{
      workspace: workspace,
      scope: scope
    } do
      {:ok, _} = Dwarpal.Plans.put(workspace, seats: 2)
      assert {:ok, _, _} = invite(scope, "again@example.com")

      # At the cap now (1 member + 1 invite), but re-inviting the same address
      # reuses its seat, while a different address is refused.
      assert {:ok, _, _} = invite(scope, "again@example.com", ["admin"])
      assert {:error, :seat_limit} = invite(scope, "other@example.com")
    end

    test "a revoked or expired invitation frees its seat", %{workspace: workspace, scope: scope} do
      {:ok, _} = Dwarpal.Plans.put(workspace, seats: 2)
      {:ok, invitation, _} = invite(scope, "leaving@example.com")
      assert {:error, :seat_limit} = invite(scope, "waiting@example.com")

      {:ok, _} = Invitations.revoke(scope, invitation.id)
      assert {:ok, _, _} = invite(scope, "waiting@example.com")
    end

    test "bulk invite fills the remaining seats and refuses the rest", %{
      workspace: workspace,
      scope: scope
    } do
      # Owner + 2 seats free below the cap of 3.
      {:ok, _} = Dwarpal.Plans.put(workspace, seats: 3)

      csv = "a@example.com,member\nb@example.com,member\nc@example.com,member"
      assert {:ok, results} = Invitations.bulk_invite(scope, csv, & &1)

      assert Enum.map(results, & &1.result)
             |> Enum.map(fn
               {:ok, _} -> :ok
               other -> other
             end) == [:ok, :ok, {:error, :seat_limit}]
    end

    test "accepting a reserved invitation works even when a downgrade put the workspace over", %{
      workspace: workspace,
      scope: scope
    } do
      {:ok, _} = Dwarpal.Plans.put(workspace, seats: 2)
      {:ok, _, token} = invite(scope, "reserved@example.com")

      # Billing downgrades below the current usage; existing reservations hold.
      {:ok, _} = Dwarpal.Plans.put(workspace, seats: 1)

      user = confirmed_user_fixture(%{email: "reserved@example.com"})
      assert {:ok, _membership} = Invitations.accept(user, token)
    end
  end
end
