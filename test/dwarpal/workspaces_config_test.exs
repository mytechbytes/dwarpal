defmodule Dwarpal.WorkspacesConfigTest do
  # Changes the global config, so it cannot run alongside other tests.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import ExUnit.CaptureLog

  alias Dwarpal.{Accounts, Callbacks, Identities, Workspaces}
  alias Dwarpal.Workspaces.Workspace

  defp personal(user), do: TestRepo.get_by(Workspace, personal_user_id: user.id)

  describe "personal workspace when switched off (the default)" do
    test "none is created when the email is verified" do
      user = user_fixture()
      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))
      {:ok, _} = Accounts.confirm_user(token)

      refute personal(user)
      assert :ok = Workspaces.after_user_verified(user)
    end
  end

  describe "personal workspace when switched on" do
    setup do
      put_config(workspace: [personal_workspace: true])
      :ok
    end

    test "is created when the email is confirmed" do
      user = user_fixture()
      refute personal(user)

      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))
      {:ok, _} = Accounts.confirm_user(token)

      workspace = personal(user)
      assert workspace
      assert Workspaces.get_membership(user, workspace).roles == ["owner"]
    end

    test "is created when the user proves the email with a magic link" do
      user = user_fixture()
      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))
      {:ok, _} = Accounts.login_user_by_magic_link(token)

      assert personal(user)
    end

    test "is created when a changed email is confirmed" do
      user = user_fixture()
      new_email = unique_user_email()

      {:ok, _} =
        Accounts.request_user_email_change(
          user,
          valid_user_password(),
          %{email: new_email},
          &"http://x/#{&1}"
        )

      assert_received {:email, %{to: [{"", ^new_email}], text_body: body}}
      [_, token] = Regex.run(~r{http://x/(\S+)}, body)
      {:ok, _} = Accounts.update_user_email(user, token)

      assert personal(user)
    end

    test "is created for a new user whose provider vouches for their email" do
      {:ok, user, :created} =
        Identities.sign_in_with_provider(:google, %{
          uid: "p-1",
          email: unique_user_email(),
          email_verified: true
        })

      assert personal(user)
    end

    test "is not created for a provider user whose email is unverified" do
      {:ok, user, :created} =
        Identities.sign_in_with_provider(:microsoft, %{
          uid: "p-2",
          email: unique_user_email(),
          email_verified: false
        })

      refute personal(user)
    end

    test "is created once, however many times it is asked for" do
      user = confirmed_user_fixture()
      {:ok, first} = Workspaces.ensure_personal_workspace(user)
      {:ok, second} = Workspaces.ensure_personal_workspace(user)

      assert first.id == second.id

      assert TestRepo.aggregate(
               from(w in Workspace, where: w.personal_user_id == ^user.id),
               :count
             ) == 1
    end

    test "an unverified user cannot get one" do
      assert {:error, :unconfirmed} = Workspaces.ensure_personal_workspace(user_fixture())
    end

    test "is named after the user, or their email when there is no name" do
      named = confirmed_user_fixture(%{name: "Asha Rao"})
      {:ok, workspace} = Workspaces.ensure_personal_workspace(named)
      assert workspace.name == "Asha Rao"
      assert workspace.slug == "asha-rao"

      plain = confirmed_user_fixture(%{email: "pat.doe@example.com"})
      {:ok, workspace} = Workspaces.ensure_personal_workspace(plain)
      assert workspace.name == "pat.doe"
      assert workspace.slug == "pat-doe"
    end

    test "two users with the same name get different slugs" do
      first = confirmed_user_fixture(%{name: "Same Name"})
      second = confirmed_user_fixture(%{name: "Same Name"})

      {:ok, a} = Workspaces.ensure_personal_workspace(first)
      {:ok, b} = Workspaces.ensure_personal_workspace(second)

      assert a.slug == "same-name"
      refute b.slug == a.slug
      assert Workspace.valid_slug?(b.slug)
    end

    test "a name that gives a reserved slug still works" do
      user = confirmed_user_fixture(%{name: "Admin"})
      {:ok, workspace} = Workspaces.ensure_personal_workspace(user)
      assert Workspace.valid_slug?(workspace.slug)
      refute workspace.slug == "admin"
    end
  end

  describe "callbacks" do
    test "workspace_created is called after a workspace is created" do
      put_config(callbacks: Dwarpal.TestCallbacks)
      workspace = workspace_fixture()

      assert_received {:workspace_created, ^workspace}
    end

    test "workspace_created is called for a personal workspace too" do
      put_config(callbacks: Dwarpal.TestCallbacks, workspace: [personal_workspace: true])
      {:ok, workspace} = Workspaces.ensure_personal_workspace(confirmed_user_fixture())

      assert_received {:workspace_created, ^workspace}
    end

    test "nothing is called when no module is set" do
      workspace_fixture()
      refute_received {:workspace_created, _}
    end

    test "events the module does not implement are skipped" do
      put_config(callbacks: Dwarpal.TestCallbacks)
      assert :ok = Callbacks.notify(:member_joined, [:workspace, :user])
    end

    test "a module that is not loaded is skipped" do
      put_config(callbacks: Dwarpal.NoSuchCallbacks)
      assert :ok = Callbacks.notify(:workspace_created, [:workspace])
    end

    test "a callback that raises is logged and does not undo the workspace" do
      put_config(callbacks: Dwarpal.RaisingCallbacks)

      log =
        capture_log(fn ->
          user = confirmed_user_fixture()

          assert {:ok, workspace} =
                   Workspaces.create_workspace(user, %{name: "Kept", slug: "kept-co"})

          assert Workspaces.get_workspace(workspace.id)
        end)

      assert log =~ "callback bug"
      assert log =~ "workspace_created"
    end
  end

  describe "path prefix" do
    test "uses the configured prefix" do
      put_config(workspace: [path_prefix: "/team"])
      assert Workspaces.path("acme", "/x") == "/team/acme/x"
      assert "team" in Workspace.reserved_slugs()
      refute "w" in Workspace.reserved_slugs()
    end
  end
end
