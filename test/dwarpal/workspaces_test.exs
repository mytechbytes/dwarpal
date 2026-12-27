defmodule Dwarpal.WorkspacesTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers

  alias Dwarpal.{Scope, Workspaces}
  alias Dwarpal.Workspaces.{Membership, Workspace}

  describe "create_workspace/2" do
    test "creates the workspace and makes the creator its owner" do
      user = confirmed_user_fixture()

      assert {:ok, workspace} =
               Workspaces.create_workspace(user, %{name: "Acme Traders", slug: "acme-traders"})

      assert workspace.name == "Acme Traders"
      assert workspace.slug == "acme-traders"
      assert workspace.locale == user.locale
      assert workspace.time_zone == user.time_zone
      assert is_nil(workspace.personal_user_id)

      membership = Workspaces.get_membership(user, workspace)
      assert membership.roles == ["owner"]
    end

    test "lowercases and trims the slug" do
      user = confirmed_user_fixture()

      assert {:ok, %{slug: "mixed-case"}} =
               Workspaces.create_workspace(user, %{"name" => "A", "slug" => "  Mixed-Case "})
    end

    test "takes locale, time zone and logo when given" do
      user = confirmed_user_fixture()

      assert {:ok, workspace} =
               Workspaces.create_workspace(user, %{
                 name: "Acme",
                 slug: "acme-co",
                 locale: "hi-IN",
                 time_zone: "Asia/Kolkata",
                 logo_url: "https://example.com/logo.png"
               })

      assert {workspace.locale, workspace.time_zone, workspace.logo_url} ==
               {"hi-IN", "Asia/Kolkata", "https://example.com/logo.png"}
    end

    test "an unverified user cannot create one" do
      user = user_fixture()
      assert {:error, :unconfirmed} = Workspaces.create_workspace(user, %{name: "A", slug: "abc"})
      assert TestRepo.aggregate(Workspace, :count) == 0
    end

    test "needs a name and slug" do
      assert {:error, changeset} = Workspaces.create_workspace(confirmed_user_fixture(), %{})
      assert %{name: ["can't be blank"], slug: ["can't be blank"]} = errors_on(changeset)
    end

    test "validates the slug shape" do
      user = confirmed_user_fixture()

      cases = [
        {"ab", "at least 3"},
        {String.duplicate("a", 41), "at most 40"},
        {"has space", "lowercase letters"},
        {"under_score", "lowercase letters"},
        {"-leading", "lowercase letters"},
        {"trailing-", "lowercase letters"},
        {"double--hyphen", "lowercase letters"},
        {"admin", "reserved"},
        {"w", "at least 3"},
        {"workspaces", "reserved"}
      ]

      for {slug, message} <- cases do
        assert {:error, changeset} = Workspaces.create_workspace(user, %{name: "A", slug: slug})

        assert Enum.any?(errors_on(changeset).slug, &(&1 =~ message)),
               "#{inspect(slug)}: #{inspect(errors_on(changeset).slug)}"
      end
    end

    test "the slug must be unique" do
      user = confirmed_user_fixture()
      workspace_fixture(user, %{slug: "taken-slug"})

      assert {:error, changeset} =
               Workspaces.create_workspace(user, %{name: "B", slug: "Taken-Slug"})

      assert "has already been taken" in errors_on(changeset).slug
    end

    test "validates locale, time zone and logo" do
      user = confirmed_user_fixture()

      assert {:error, changeset} =
               Workspaces.create_workspace(user, %{
                 name: "A",
                 slug: "valid-slug",
                 locale: "fr-FR",
                 time_zone: "nowhere",
                 logo_url: "javascript:alert(1)"
               })

      assert %{locale: ["is invalid"], time_zone: ["must look like Area/City"], logo_url: [_]} =
               errors_on(changeset)
    end

    test "a slug that another workspace used to have cannot be taken" do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "old-name"})
      scope = workspace_scope(owner, workspace)
      {:ok, _} = Workspaces.update_workspace(scope, %{slug: "new-name"})

      assert {:error, changeset} =
               Workspaces.create_workspace(confirmed_user_fixture(), %{
                 name: "B",
                 slug: "old-name"
               })

      assert "has already been taken" in errors_on(changeset).slug
    end
  end

  describe "change_new_workspace/1" do
    test "returns a changeset without checking the database" do
      changeset = Workspaces.change_new_workspace(%{name: "A", slug: "abc-co"})
      assert changeset.valid?
    end
  end

  describe "slugs" do
    test "suggest_slug/1 makes a slug from a name" do
      assert Workspaces.suggest_slug("Acme  Traders & Co.") == "acme-traders-co"
      assert Workspaces.suggest_slug("  --Hello-- ") == "hello"
      assert Workspaces.suggest_slug("हिन्दी") == ""
      assert Workspaces.suggest_slug(String.duplicate("ab ", 30)) |> String.length() <= 40
    end

    test "available_slug/1 returns the plain slug when it is free and valid" do
      assert Workspaces.available_slug("Free Slug Name") == "free-slug-name"
    end

    test "available_slug/1 adds a suffix when the slug is taken, reserved or too short" do
      workspace_fixture(nil, %{slug: "popular-name"})

      for name <- ["Popular Name", "Admin", "ab", "!!!"] do
        slug = Workspaces.available_slug(name)
        assert Workspace.valid_slug?(slug), "#{inspect(name)} gave #{inspect(slug)}"
        refute slug == Workspaces.suggest_slug(name)
        refute Workspaces.slug_in_use?(slug)
      end
    end

    test "slug_in_use?/1 sees current and former slugs" do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "first-slug"})
      assert Workspaces.slug_in_use?("first-slug")

      {:ok, _} =
        Workspaces.update_workspace(workspace_scope(owner, workspace), %{slug: "second-slug"})

      assert Workspaces.slug_in_use?("first-slug")
      assert Workspaces.slug_in_use?("second-slug")
      refute Workspaces.slug_in_use?("never-used")
    end

    test "valid_slug?/1" do
      assert Workspace.valid_slug?("acme")
      assert Workspace.valid_slug?("a-b-c")
      refute Workspace.valid_slug?("w")
      refute Workspace.valid_slug?(nil)
      assert "w" in Workspace.reserved_slugs()
    end
  end

  describe "finding workspaces" do
    test "get_workspace/1 and get_workspace_by_slug/1" do
      workspace = workspace_fixture(nil, %{slug: "find-me"})

      assert Workspaces.get_workspace(workspace.id).id == workspace.id
      assert Workspaces.get_workspace_by_slug("FIND-ME").id == workspace.id
      refute Workspaces.get_workspace_by_slug("nope")
      refute Workspaces.get_workspace(Ecto.UUID.generate())
    end

    test "get_membership/2" do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner)

      assert %Membership{roles: ["owner"]} = Workspaces.get_membership(owner, workspace)
      refute Workspaces.get_membership(confirmed_user_fixture(), workspace)
    end

    test "list_workspaces/1 lists the user's workspaces by name" do
      user = confirmed_user_fixture()
      b = workspace_fixture(user, %{name: "Bravo"})
      a = workspace_fixture(user, %{name: "Alpha"})
      workspace_fixture(nil, %{name: "Someone else's"})

      assert [{first, m1}, {second, _}] = Workspaces.list_workspaces(user)
      assert {first.id, second.id} == {a.id, b.id}
      assert m1.roles == ["owner"]
    end

    test "list_workspaces/1 puts the last used workspace first" do
      user = confirmed_user_fixture()
      workspace_fixture(user, %{name: "Alpha"})
      zulu = workspace_fixture(user, %{name: "Zulu"})
      user = Workspaces.touch_last_used(user, zulu)

      assert [{%{name: "Zulu"}, _}, {%{name: "Alpha"}, _}] = Workspaces.list_workspaces(user)
    end

    test "list_workspaces/1 is empty for a user with none" do
      assert Workspaces.list_workspaces(confirmed_user_fixture()) == []
    end
  end

  describe "load_scope/2" do
    test "builds the scope for a member, with permissions from their roles" do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "acme-co"})
      admin = confirmed_user_fixture()
      membership_fixture(workspace, admin, ["admin"])

      assert {:ok, %Scope{} = scope} = Workspaces.load_scope(owner, "acme-co")
      assert scope.workspace.id == workspace.id
      assert scope.membership.roles == ["owner"]
      assert scope.permissions == :all

      assert {:ok, admin_scope} = Workspaces.load_scope(admin, "ACME-CO")
      assert Scope.permitted?(admin_scope, "settings:edit")
      refute Scope.permitted?(admin_scope, "invoice:create")
    end

    test "is not found for someone who is not a member, or for a missing workspace" do
      workspace = workspace_fixture(nil, %{slug: "private-co"})
      outsider = confirmed_user_fixture()

      assert :error = Workspaces.load_scope(outsider, workspace.slug)
      assert :error = Workspaces.load_scope(outsider, "does-not-exist")
    end

    test "loads the scope in one query" do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner)
      parent = self()
      handler = "count-#{System.unique_integer()}"

      :telemetry.attach(
        handler,
        [:dwarpal, :test_repo, :query],
        # Not the runtime settings: they are cached, and another test may clear
        # the cache meanwhile.
        fn _, _, meta, _ ->
          if self() == parent and meta[:source] != "dwarpal_settings", do: send(parent, :query)
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      {:ok, _} = Workspaces.load_scope(owner, workspace.slug)

      assert_received :query
      refute_received :query
    end

    test "an old slug redirects to the current one for members only" do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "before-co"})

      {:ok, _} =
        Workspaces.update_workspace(workspace_scope(owner, workspace), %{slug: "after-co"})

      assert {:redirect, "after-co"} = Workspaces.load_scope(owner, "before-co")
      assert {:ok, _} = Workspaces.load_scope(owner, "after-co")
      assert :error = Workspaces.load_scope(confirmed_user_fixture(), "before-co")
    end
  end

  describe "last used workspace" do
    test "touch_last_used/2 saves it and skips the query when unchanged" do
      user = confirmed_user_fixture()
      workspace = workspace_fixture(user)

      updated = Workspaces.touch_last_used(user, workspace)
      assert updated.last_workspace_id == workspace.id
      assert Dwarpal.Accounts.get_user!(user.id).last_workspace_id == workspace.id

      assert Workspaces.touch_last_used(updated, workspace) == updated
    end

    test "landing_path/1 points at the last used workspace" do
      user = confirmed_user_fixture()
      assert Workspaces.landing_path(user) == nil

      workspace = workspace_fixture(user, %{slug: "landing-co"})
      user = Workspaces.touch_last_used(user, workspace)
      assert Workspaces.landing_path(user) == "/w/landing-co"
    end

    test "landing_path/1 is nil once the user has left that workspace" do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner)
      member = confirmed_user_fixture()
      membership = membership_fixture(workspace, member)
      member = Workspaces.touch_last_used(member, workspace)
      assert Workspaces.landing_path(member)

      TestRepo.delete!(membership)
      assert Workspaces.landing_path(member) == nil
    end

    test "path/2 uses the configured prefix" do
      assert Workspaces.path("acme") == "/w/acme"
      assert Workspaces.path("acme", "/invoices") == "/w/acme/invoices"
      assert Workspaces.path(%Workspace{slug: "acme"}, "/x") == "/w/acme/x"
    end
  end

  describe "update_workspace/2" do
    setup do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "settings-co", name: "Settings Co"})
      %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
    end

    test "changes name, logo, locale and time zone", %{scope: scope} do
      assert {:ok, updated} =
               Workspaces.update_workspace(scope, %{
                 name: "New Name",
                 logo_url: "https://example.com/l.png",
                 locale: "hi-IN",
                 time_zone: "Asia/Kolkata"
               })

      assert {updated.name, updated.locale, updated.time_zone} ==
               {"New Name", "hi-IN", "Asia/Kolkata"}

      assert updated.slug == "settings-co"
    end

    test "changing the slug keeps the old one as a redirect", %{owner: owner, scope: scope} do
      assert {:ok, %{slug: "renamed-co"}} =
               Workspaces.update_workspace(scope, %{slug: "renamed-co"})

      assert {:redirect, "renamed-co"} = Workspaces.load_scope(owner, "settings-co")
    end

    test "can go back to an earlier slug", %{owner: owner, scope: scope, workspace: workspace} do
      {:ok, _} = Workspaces.update_workspace(scope, %{slug: "renamed-co"})
      scope = workspace_scope(owner, workspace)

      assert {:ok, %{slug: "settings-co"}} =
               Workspaces.update_workspace(scope, %{slug: "settings-co"})

      assert {:ok, _} = Workspaces.load_scope(owner, "settings-co")
      assert {:redirect, "settings-co"} = Workspaces.load_scope(owner, "renamed-co")
    end

    test "cannot take another workspace's slug or former slug", %{scope: scope} do
      other_owner = confirmed_user_fixture()
      other = workspace_fixture(other_owner, %{slug: "other-co"})

      {:ok, _} =
        Workspaces.update_workspace(workspace_scope(other_owner, other), %{slug: "other-new"})

      assert {:error, changeset} = Workspaces.update_workspace(scope, %{slug: "other-new"})
      assert "has already been taken" in errors_on(changeset).slug

      assert {:error, changeset} = Workspaces.update_workspace(scope, %{slug: "other-co"})
      assert "has already been taken" in errors_on(changeset).slug
    end

    test "returns the changeset for bad values", %{scope: scope} do
      assert {:error, changeset} = Workspaces.update_workspace(scope, %{name: "", slug: "ab"})
      assert %{name: ["can't be blank"], slug: [_]} = errors_on(changeset)
    end

    test "needs the settings:edit permission", %{workspace: workspace} do
      viewer = confirmed_user_fixture()
      membership_fixture(workspace, viewer, ["viewer"])
      admin = confirmed_user_fixture()
      membership_fixture(workspace, admin, ["admin"])

      assert {:error, :forbidden} =
               Workspaces.update_workspace(workspace_scope(viewer, workspace), %{name: "Nope"})

      assert {:ok, %{name: "By Admin"}} =
               Workspaces.update_workspace(workspace_scope(admin, workspace), %{name: "By Admin"})
    end

    test "needs a workspace in the scope" do
      assert {:error, :forbidden} =
               Workspaces.update_workspace(Scope.new(permissions: :all), %{name: "x"})
    end

    test "change_workspace/2 returns a changeset" do
      changeset =
        Workspaces.change_workspace(
          %Workspace{name: "A", slug: "abc", locale: "en-IN", time_zone: "Etc/UTC"},
          %{name: "B"}
        )

      assert changeset.valid?
    end
  end

  describe "soft_delete_workspace/1 (WS-10)" do
    setup do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "lifecycle-co", name: "Lifecycle Co"})
      %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
    end

    test "an owner soft-deletes it, and it stops resolving and leaves the list", %{
      scope: scope,
      owner: owner,
      workspace: workspace
    } do
      assert {:ok, deleted} = Workspaces.soft_delete_workspace(scope)
      assert deleted.deleted_at

      assert :error = Workspaces.load_scope(owner, workspace.slug)
      assert Workspaces.list_workspaces(owner) == []
    end

    test "a non-owner member cannot", %{workspace: workspace} do
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["admin"])
      scope = workspace_scope(member, workspace)

      assert {:error, :forbidden} = Workspaces.soft_delete_workspace(scope)
    end

    test "a personal workspace cannot be deleted", %{owner: owner} do
      {:ok, personal} = Workspaces.ensure_personal_workspace(owner)
      scope = workspace_scope(owner, personal)

      assert {:error, :personal_workspace} = Workspaces.soft_delete_workspace(scope)
    end

    test "a scope already pointing at a deleted workspace is reported", %{scope: scope} do
      {:ok, deleted} = Workspaces.soft_delete_workspace(scope)
      stale = %{scope | workspace: deleted}
      assert {:error, :already_deleted} = Workspaces.soft_delete_workspace(stale)
    end
  end

  describe "restore_workspace/2 and list_deleted_workspaces/1 (WS-10)" do
    setup do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "restore-co", name: "Restore Co"})
      {:ok, _} = Workspaces.soft_delete_workspace(workspace_scope(owner, workspace))
      %{owner: owner, workspace: workspace}
    end

    test "the owner sees and restores it within retention", %{owner: owner, workspace: workspace} do
      assert [%{id: id}] = Workspaces.list_deleted_workspaces(owner)
      assert id == workspace.id

      assert {:ok, restored} = Workspaces.restore_workspace(owner, workspace.id)
      assert is_nil(restored.deleted_at)

      assert {:ok, _} = Workspaces.load_scope(owner, workspace.slug)
      assert Workspaces.list_deleted_workspaces(owner) == []
    end

    test "a non-owner cannot restore it", %{workspace: workspace} do
      member = confirmed_user_fixture()
      membership_fixture(workspace, member, ["admin"])
      assert {:error, :forbidden} = Workspaces.restore_workspace(member, workspace.id)

      stranger = confirmed_user_fixture()
      assert {:error, :forbidden} = Workspaces.restore_workspace(stranger, workspace.id)
    end

    test "it cannot be restored once the retention window has passed", %{
      owner: owner,
      workspace: workspace
    } do
      backdate_deletion(workspace, 31)

      assert Workspaces.list_deleted_workspaces(owner) == []
      assert {:error, :expired} = Workspaces.restore_workspace(owner, workspace.id)
    end

    test "restoring a workspace that was never deleted is not found", %{owner: owner} do
      live = workspace_fixture(owner, %{slug: "still-here"})
      assert {:error, :not_found} = Workspaces.restore_workspace(owner, live.id)
      assert {:error, :not_found} = Workspaces.restore_workspace(owner, Ecto.UUID.generate())
    end
  end

  describe "suspend_workspace/2 and unsuspend_workspace/2 (WS-10)" do
    setup do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "suspend-co", name: "Suspend Co"})

      operator = confirmed_user_fixture()
      {:ok, operator} = Dwarpal.Platform.grant(operator, "platform_admin")

      %{owner: owner, workspace: workspace, operator: Scope.for_user(operator)}
    end

    test "a platform operator suspends and lifts it", %{operator: operator, workspace: workspace} do
      assert {:ok, suspended} = Workspaces.suspend_workspace(operator, workspace.id)
      assert Workspace.suspended?(suspended)

      assert {:ok, active} = Workspaces.unsuspend_workspace(operator, workspace.id)
      assert Workspace.active?(active)
    end

    test "a member without the platform permission cannot", %{owner: owner, workspace: workspace} do
      assert {:error, :forbidden} =
               Workspaces.suspend_workspace(Scope.for_user(owner), workspace.id)
    end

    test "suspending a soft-deleted workspace is not found", %{
      operator: operator,
      owner: owner,
      workspace: workspace
    } do
      {:ok, _} = Workspaces.soft_delete_workspace(workspace_scope(owner, workspace))
      assert {:error, :not_found} = Workspaces.suspend_workspace(operator, workspace.id)
    end
  end

  describe "purge_due_workspaces/0 (WS-10)" do
    test "removes only soft-deletes past the retention window" do
      owner = confirmed_user_fixture()
      due = workspace_fixture(owner, %{slug: "due-co"})
      recent = workspace_fixture(owner, %{slug: "recent-co"})

      {:ok, _} = Workspaces.soft_delete_workspace(workspace_scope(owner, due))
      {:ok, _} = Workspaces.soft_delete_workspace(workspace_scope(owner, recent))
      backdate_deletion(due, 31)

      assert {1, 0} = Workspaces.purge_due_workspaces()

      repo = Dwarpal.Config.get(:repo)
      assert Dwarpal.Tenant.system(fn -> repo.get(Workspace, due.id) end) == nil
      assert Dwarpal.Tenant.system(fn -> repo.get(Workspace, recent.id) end)
    end
  end

  defp backdate_deletion(workspace, days) do
    repo = Dwarpal.Config.get(:repo)
    at = DateTime.add(DateTime.utc_now(:second), -days * 86_400, :second)

    Dwarpal.Tenant.system(fn ->
      workspace |> Ecto.Changeset.change(deleted_at: at) |> repo.update!()
    end)
  end
end
