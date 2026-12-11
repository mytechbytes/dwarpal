defmodule Dwarpal.IdentityOnlyTest do
  # The config is global, so this cannot run beside other tests.
  use ExUnit.Case, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Audit, Identities, Platform, Query, Scope}
  alias Dwarpal.IdentityOnlyRepo, as: Repo

  # A table an app with no workspaces would add: rows that belong to a person.
  defmodule Note do
    use Ecto.Schema

    @primary_key {:id, :binary_id, autogenerate: true}
    schema "identity_only_notes" do
      field :body, :string
      field :user_id, :binary_id
    end
  end

  defmodule CreateNotes do
    use Ecto.Migration

    def change do
      create table(:identity_only_notes, primary_key: false) do
        add :id, :binary_id, primary_key: true
        add :body, :string
        add :user_id, references(:dwarpal_users, type: :uuid, on_delete: :delete_all), null: false
      end
    end
  end

  setup_all do
    config = Repo.test_config()
    Ecto.Adapters.Postgres.storage_down(config)
    :ok = Ecto.Adapters.Postgres.storage_up(config)
    {:ok, pid} = Repo.start_link(config)

    # Only the identity migrations: there is no workspaces table at all.
    migrations =
      Dwarpal.Migrations.files(:none)
      |> Enum.with_index(1)
      |> Enum.map(fn {file, version} ->
        # Already compiled by test_helper.exs, which runs the full set.
        name = file |> Dwarpal.Migrations.name() |> Macro.camelize()
        {version, Module.concat([Dwarpal.Migrations.V1, name])}
      end)

    Ecto.Migrator.run(Repo, migrations ++ [{1_000, CreateNotes}], :up, all: true, log: false)

    on_exit(fn ->
      ref = Process.monitor(pid)
      Process.exit(pid, :shutdown)

      receive do
        {:DOWN, ^ref, _, _, _} -> :ok
      after
        5_000 -> :ok
      end

      Ecto.Adapters.Postgres.storage_down(config)
    end)

    :ok
  end

  setup do
    put_config(repo: Repo)
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  defp tables do
    %{rows: rows} =
      Repo.query!(
        "SELECT table_name FROM information_schema.tables WHERE table_schema = 'public'"
      )

    rows |> List.flatten() |> MapSet.new()
  end

  test "the database has the identity tables and none of the workspace ones" do
    tables = tables()

    for table <- ~w(dwarpal_users dwarpal_user_tokens dwarpal_identities dwarpal_audit_events),
        do: assert(table in tables)

    for table <- ~w(dwarpal_workspaces dwarpal_memberships dwarpal_workspace_apps
                    dwarpal_invitations dwarpal_files) do
      refute table in tables
    end
  end

  describe "signing up and in" do
    test "register, verify the email, sign in, and use the session" do
      user = user_fixture()
      refute Accounts.confirmed?(user)

      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))
      assert {:ok, user} = Accounts.confirm_user(token)
      assert Accounts.confirmed?(user)

      assert {:ok, ^user} = signed_in(user.email)

      raw = Accounts.generate_user_session_token(user, user_agent: "Firefox", ip: "10.0.0.1")
      assert Accounts.get_user_by_session_token(raw).id == user.id
      assert [%{current?: true}] = Accounts.list_user_sessions(user, raw)
    end

    defp signed_in(email) do
      with {:ok, user} <- Accounts.authenticate(email, valid_user_password(), ip: "10.0.0.1") do
        {:ok, Accounts.get_user!(user.id)}
      end
    end

    test "an email link signs in" do
      user = confirmed_user_fixture()
      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))
      assert {:ok, {signed_in, _expired}} = Accounts.login_user_by_magic_link(token)
      assert signed_in.id == user.id
    end

    test "a password reset works and ends the other sessions" do
      user = confirmed_user_fixture()
      raw = Accounts.generate_user_session_token(user)

      token = extract_user_token(&Accounts.deliver_user_reset_password_instructions(user, &1))
      assert {:ok, user} = Accounts.get_user_by_reset_password_token(token) |> reset()

      refute Accounts.get_user_by_session_token(raw)
      assert {:ok, _} = Accounts.authenticate(user.email, "another-long-password")
    end

    defp reset(user), do: Accounts.reset_user_password(user, %{password: "another-long-password"})

    test "a provider account creates a user and signs in again" do
      claims = %{uid: "g-1", email: "idp@example.com", email_verified: true, name: "Ida"}

      assert {:ok, user, :created} = Identities.sign_in_with_provider(:google, claims)
      assert {:ok, again, :existing} = Identities.sign_in_with_provider(:google, claims)
      assert again.id == user.id
      assert [%{provider: "google"}] = Identities.list_identities(user)
    end

    test "too many wrong passwords lock the account" do
      user = confirmed_user_fixture()

      put_config(lockout: [max_attempts: 2], rate_limits: [sign_in: {100, :minute}])

      assert {:error, :invalid_credentials} =
               Accounts.authenticate(user.email, "wrong-password-1")

      assert {:error, :invalid_credentials} =
               Accounts.authenticate(user.email, "wrong-password-2")

      assert {:error, :locked} = Accounts.authenticate(user.email, valid_user_password())
    end

    test "verifying an email does nothing about workspaces" do
      assert :ok = Dwarpal.Workspaces.after_user_verified(confirmed_user_fixture())
    end
  end

  describe "the audit log without workspaces" do
    test "events are stored with no workspace and a platform admin reads them" do
      user = confirmed_user_fixture()
      {:ok, _} = Accounts.authenticate(user.email, valid_user_password(), ip: "10.0.0.2")
      Audit.log("note.exported", actor: user, metadata: %{count: 3})

      {:ok, admin} = confirmed_user_fixture() |> Platform.grant("platform_admin")
      events = Audit.list_platform(Scope.for_user(admin))

      assert Enum.all?(events, &is_nil(&1.workspace_id))
      assert Enum.map(events, & &1.action) |> Enum.member?("note.exported")

      assert [%{action: "note.exported"}] =
               Audit.list_platform(Scope.for_user(admin), action: "note.exported")

      assert [%{action: "note.exported"}] =
               Audit.list_platform(Scope.for_user(admin), actor: user.id, action: "note.exported")

      assert [] =
               Audit.list_platform(Scope.for_user(admin),
                 actor: admin.id,
                 action: "note.exported"
               )
    end

    test "only a platform permission reads it" do
      user = confirmed_user_fixture()
      {:ok, support} = confirmed_user_fixture() |> Platform.grant("support")

      assert_raise Dwarpal.ForbiddenError, fn -> Audit.list_platform(Scope.for_user(user)) end
      assert_raise Dwarpal.ForbiddenError, fn -> Audit.list_platform(Scope.for_user(support)) end
      assert_raise Dwarpal.ForbiddenError, fn -> Audit.list_platform(Scope.new()) end
    end

    test "a workspace permission is not enough, and there is no workspace to hold one" do
      scope = Scope.for_user(confirmed_user_fixture())
      refute Dwarpal.can?(scope, "audit:read")
      assert_raise Dwarpal.ForbiddenError, fn -> Audit.list(scope) end
    end
  end

  describe "data that belongs to a person" do
    test "owned/2 returns only the signed-in user's rows" do
      alice = Scope.for_user(confirmed_user_fixture())
      bob = Scope.for_user(confirmed_user_fixture())

      for {scope, body} <- [{alice, "a1"}, {alice, "a2"}, {bob, "b1"}] do
        Repo.insert!(Query.put_owner(%Note{body: body}, scope))
      end

      assert Note |> Query.owned(alice) |> Repo.all() |> Enum.map(& &1.body) |> Enum.sort() == [
               "a1",
               "a2"
             ]

      assert Note |> Query.owned(bob) |> Repo.all() |> Enum.map(& &1.body) == ["b1"]
    end

    test "a scope with no user is refused" do
      assert_raise Dwarpal.MissingScopeError, ~r/signed-in user/, fn ->
        Query.owned(Note, Scope.new())
      end

      assert_raise Dwarpal.MissingScopeError, fn -> Query.put_owner(%Note{}, Scope.new()) end
    end
  end
end
