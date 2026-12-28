defmodule Dwarpal.AdminTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Admin, ForbiddenError, Scope}

  defp admin_scope do
    {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    Scope.for_user(admin)
  end

  defp support_scope do
    {:ok, support} = Dwarpal.Platform.grant(confirmed_user_fixture(), "support")
    Scope.for_user(support)
  end

  describe "search_users/3" do
    test "finds users by email and lists the newest for a blank query" do
      scope = admin_scope()
      alice = confirmed_user_fixture(%{email: "alice@example.com"})
      _bob = confirmed_user_fixture(%{email: "bob@example.com"})

      assert [found] = Admin.search_users(scope, "alice@")
      assert found.id == alice.id

      assert length(Admin.search_users(scope, "")) >= 3
    end

    test "pages with :limit and :offset and counts the whole match" do
      scope = admin_scope()
      for n <- 1..5, do: confirmed_user_fixture(%{email: "pager#{n}@paging.test"})

      assert Admin.count_users(scope, "paging.test") == 5

      pages =
        for offset <- [0, 2, 4] do
          scope
          |> Admin.search_users("paging.test", limit: 2, offset: offset)
          |> Enum.map(& &1.id)
        end

      assert Enum.map(pages, &length/1) == [2, 2, 1]
      assert pages |> List.flatten() |> Enum.uniq() |> length() == 5
    end

    test "filters by status in the query, and the count agrees" do
      scope = admin_scope()
      suspended = confirmed_user_fixture(%{email: "sus@filter.test"})
      _fine = confirmed_user_fixture(%{email: "fine@filter.test"})
      {:ok, _} = Admin.suspend_user(scope, suspended.id)

      assert [%{id: id}] = Admin.search_users(scope, "filter.test", status: ["suspended"])
      assert id == suspended.id
      assert Admin.count_users(scope, "filter.test", status: ["suspended"]) == 1
      assert Admin.count_users(scope, "filter.test") == 2
      assert Admin.count_users(scope, "filter.test", status: ["locked"]) == 0
    end

    test "support may read, a plain user may not" do
      alice = confirmed_user_fixture(%{email: "alice@example.com"})
      assert [_ | _] = Admin.search_users(support_scope(), "alice")

      assert_raise ForbiddenError, fn ->
        Admin.search_users(Scope.for_user(alice), "alice")
      end
    end
  end

  describe "get_user/2" do
    test "returns a user by id and nil for an unknown or malformed id" do
      scope = admin_scope()
      user = confirmed_user_fixture()

      assert Admin.get_user(scope, user.id).id == user.id
      assert Admin.get_user(scope, Ecto.UUID.generate()) == nil
      assert Admin.get_user(scope, "not-a-uuid") == nil
    end
  end

  describe "search_workspaces/3" do
    test "finds workspaces by slug or name" do
      scope = admin_scope()
      owner = confirmed_user_fixture()
      workspace_fixture(owner, %{slug: "acme-co", name: "Acme Traders"})

      assert [found] = Admin.search_workspaces(scope, "acme")
      assert found.slug == "acme-co"
      assert [_] = Admin.search_workspaces(scope, "Traders")
    end

    test "pages, counts and filters by status" do
      scope = admin_scope()
      owner = confirmed_user_fixture()
      for n <- 1..3, do: workspace_fixture(owner, %{slug: "pg-ws-#{n}", name: "Pager #{n}"})

      {:ok, _} =
        Dwarpal.Workspaces.suspend_workspace(
          scope,
          Admin.search_workspaces(scope, "pg-ws-2") |> hd() |> Map.fetch!(:id)
        )

      assert Admin.count_workspaces(scope, "pg-ws") == 3
      assert length(Admin.search_workspaces(scope, "pg-ws", limit: 2, offset: 2)) == 1

      assert [%{slug: "pg-ws-2"}] = Admin.search_workspaces(scope, "pg-ws", status: ["suspended"])
      assert Admin.count_workspaces(scope, "pg-ws", status: ["suspended"]) == 1
      assert Admin.count_workspaces(scope, "pg-ws", status: ["deleted"]) == 0
    end
  end

  describe "suspend_user/2 and unsuspend_user/2" do
    test "suspends, ends sessions and lifts" do
      scope = admin_scope()
      user = confirmed_user_fixture()
      token = Accounts.generate_user_session_token(user)

      assert {:ok, suspended} = Admin.suspend_user(scope, user.id)
      assert Accounts.suspended?(suspended)
      # The session no longer resolves to the user.
      assert Accounts.get_user_by_session_token(token) == nil

      assert {:ok, lifted} = Admin.unsuspend_user(scope, user.id)
      refute Accounts.suspended?(lifted)
    end

    test "a read-only operator may not suspend" do
      user = confirmed_user_fixture()
      assert Admin.suspend_user(support_scope(), user.id) == {:error, :forbidden}
    end

    test "an operator may not suspend their own account" do
      scope = admin_scope()

      assert Admin.suspend_user(scope, scope.user.id) == {:error, :forbidden}
      refute Accounts.suspended?(Accounts.get_user!(scope.user.id))
    end

    test "unknown id is not found" do
      assert Admin.suspend_user(admin_scope(), Ecto.UUID.generate()) == {:error, :not_found}
    end
  end

  describe "reset_sign_in/2" do
    test "ends sessions and clears a lockout" do
      scope = admin_scope()
      user = confirmed_user_fixture()
      token = Accounts.generate_user_session_token(user)

      # Put the account into a locked state.
      {:ok, user} =
        user
        |> Ecto.Changeset.change(
          failed_attempts: 5,
          locked_until:
            DateTime.utc_now() |> DateTime.add(3600, :second) |> DateTime.truncate(:second)
        )
        |> Dwarpal.TestRepo.update()

      assert Accounts.locked?(user)
      assert {:ok, reset} = Admin.reset_sign_in(scope, user.id)
      refute Accounts.locked?(reset)
      assert Accounts.get_user_by_session_token(token) == nil
    end
  end

  describe "sign-in gates for a suspended account" do
    setup do
      {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
      user = confirmed_user_fixture()
      {:ok, _} = Admin.suspend_user(Scope.for_user(admin), user.id)
      %{user: user}
    end

    test "password sign-in is refused", %{user: user} do
      assert {:error, :suspended} = Accounts.authenticate(user.email, valid_user_password())
    end

    test "a magic link is refused", %{user: user} do
      {encoded, token} =
        Dwarpal.Accounts.UserToken.build_email_token(user, "magic_link", user.email)

      Dwarpal.TestRepo.insert!(token)
      assert {:error, :not_found} = Accounts.login_user_by_magic_link(encoded)
    end
  end

  describe "API tokens of a blocked account (TK-06, TK-07)" do
    setup do
      Dwarpal.ConfigHelpers.put_config(
        token_signing_secret: "2qbKhVXjxYdZCvNfJHa3A2b/u7AqomTXX8lRD/PsxIk="
      )

      user = confirmed_user_fixture()
      {:ok, {_token, personal}} = Dwarpal.ApiTokens.create_personal_token(user)
      %{user: user, personal: personal, pair: Dwarpal.ApiTokens.issue_pair(user)}
    end

    test "lifting a suspension restores personal tokens only", ctx do
      scope = admin_scope()
      {:ok, _} = Admin.suspend_user(scope, ctx.user.id)
      {:ok, _} = Admin.unsuspend_user(scope, ctx.user.id)

      assert {:ok, _, _} = Dwarpal.ApiTokens.authenticate(ctx.personal)
      assert Dwarpal.ApiTokens.refresh(ctx.pair.refresh) == :error
    end

    test "a sign-in reset revokes personal and refresh tokens", ctx do
      {:ok, _} = Admin.reset_sign_in(admin_scope(), ctx.user.id)

      assert Dwarpal.ApiTokens.authenticate(ctx.personal) == :error
      assert Dwarpal.ApiTokens.refresh(ctx.pair.refresh) == :error
    end
  end
end
