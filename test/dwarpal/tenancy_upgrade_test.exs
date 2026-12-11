defmodule Dwarpal.TenancyUpgradeTest do
  @moduledoc """
  An app starts identity-only, gets users and its own data, then turns
  workspaces on: the same database, the same rows, no reset.
  """
  # The config is global, so this cannot run beside other tests.
  use ExUnit.Case, async: false

  import Dwarpal.TestHelpers

  alias Dwarpal.{Config, Migrations, Workspaces}
  alias Dwarpal.UpgradeRepo, as: Repo

  # The host app's own table: notes that belong to a user.
  defmodule CreateNotes do
    use Ecto.Migration

    def change do
      create table(:upgrade_notes, primary_key: false) do
        add :id, :binary_id, primary_key: true
        add :body, :string
        add :user_id, references(:dwarpal_users, type: :uuid, on_delete: :delete_all), null: false
      end
    end
  end

  # What the app writes when it moves the table to workspaces.
  defmodule AdoptNotes do
    use Ecto.Migration

    def up, do: Dwarpal.Migration.adopt_table(:upgrade_notes)
    def down, do: Dwarpal.Migration.unadopt_table(:upgrade_notes)
  end

  @notes 1_000
  @adopt 2_000

  setup_all do
    config = Repo.test_config()
    Ecto.Adapters.Postgres.storage_down(config)
    :ok = Ecto.Adapters.Postgres.storage_up(config)
    {:ok, pid} = Repo.start_link(config)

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

  defp load_config(tenancy) do
    Config.load!(repo: Repo, tenancy: tenancy, rls: [enabled: false])
  end

  # The shipped migrations of a mode, as `{version, module}`; versions follow the
  # order the files must run in, so the later ones are higher.
  defp shipped(files) do
    all = Migrations.files(:workspaces)

    for file <- files do
      name = file |> Migrations.name() |> Macro.camelize()
      {Enum.find_index(all, &(&1 == file)) + 1, Module.concat([Dwarpal.Migrations.V1, name])}
    end
  end

  defp migrate(list), do: Ecto.Migrator.run(Repo, list, :up, all: true, log: false)

  defp tables do
    %{rows: rows} =
      Repo.query!(
        "SELECT table_name FROM information_schema.tables WHERE table_schema = 'public'"
      )

    rows |> List.flatten() |> MapSet.new()
  end

  defp insert_note(user, body) do
    Repo.query!("INSERT INTO upgrade_notes (id, body, user_id) VALUES ($1, $2, $3)", [
      Ecto.UUID.dump!(Ecto.UUID.generate()),
      body,
      Ecto.UUID.dump!(user.id)
    ])
  end

  defp workspace_of(note_body) do
    %{rows: [[id]]} =
      Repo.query!("SELECT workspace_id FROM upgrade_notes WHERE body = $1", [note_body])

    id && Ecto.UUID.load!(id)
  end

  test "from identity only to personal workspaces, with data in the way" do
    original = Config.get()
    on_exit(fn -> Config.load!(original) end)

    ## 1. Identity only: users and the app's own rows.
    identity = shipped(Migrations.files(:none))
    migrate(identity ++ [{@notes, CreateNotes}])
    load_config(:none)

    refute "dwarpal_workspaces" in tables()

    ana = confirmed_user_fixture()
    bo = confirmed_user_fixture()
    cy = user_fixture()

    for {user, body} <- [{ana, "ana-1"}, {ana, "ana-2"}, {bo, "bo-1"}, {cy, "cy-1"}],
        do: insert_note(user, body)

    assert_raise Dwarpal.TenancyError, fn -> Workspaces.list_workspaces(ana) end

    ## 2. Workspaces are turned on: the missing migrations, then the config.
    everything = shipped(Migrations.files(:workspaces))
    migrate(everything ++ [{@notes, CreateNotes}])
    assert "dwarpal_workspaces" in tables()
    load_config(:personal)

    # The foreign keys the identity migrations left out are there now.
    assert %{rows: [[2]]} =
             Repo.query!("""
             SELECT count(*) FROM pg_constraint WHERE conname IN
               ('dwarpal_audit_events_workspace_id_fkey', 'dwarpal_users_last_workspace_id_fkey')
             """)

    ## 3. The app moves its table before anyone has a workspace: refused.
    assert_raise Postgrex.Error, ~r/4 row\(s\) of upgrade_notes belong to a user with no/, fn ->
      migrate(everything ++ [{@notes, CreateNotes}, {@adopt, AdoptNotes}])
    end

    # Nothing was half done.
    assert %{rows: []} =
             Repo.query!("""
             SELECT 1 FROM information_schema.columns
             WHERE table_name = 'upgrade_notes' AND column_name = 'workspace_id'
             """)

    ## 4. Backfill: verified users get a workspace, the unverified one cannot.
    assert %{created: 2, existing: 0, unconfirmed: 1, failed: 0} =
             Workspaces.backfill_personal_workspaces()

    assert_raise Postgrex.Error, ~r/1 row\(s\) of upgrade_notes/, fn ->
      migrate(everything ++ [{@notes, CreateNotes}, {@adopt, AdoptNotes}])
    end

    ## 5. Cy verifies the email, gets a workspace, and the move goes through.
    {:ok, _cy} = cy |> Dwarpal.Accounts.User.confirm_changeset() |> Repo.update()
    assert %{created: 1, existing: 2, unconfirmed: 0} = Workspaces.backfill_personal_workspaces()
    migrate(everything ++ [{@notes, CreateNotes}, {@adopt, AdoptNotes}])

    [{ana_ws, _}] = Workspaces.list_workspaces(ana)
    [{bo_ws, _}] = Workspaces.list_workspaces(bo)
    assert workspace_of("ana-1") == ana_ws.id
    assert workspace_of("ana-2") == ana_ws.id
    assert workspace_of("bo-1") == bo_ws.id
    assert workspace_of("cy-1") not in [ana_ws.id, bo_ws.id, nil]

    # Required, indexed, and under a row-level security policy.
    assert %{rows: [["NO"]]} =
             Repo.query!("""
             SELECT is_nullable FROM information_schema.columns
             WHERE table_name = 'upgrade_notes' AND column_name = 'workspace_id'
             """)

    assert %{rows: [["dwarpal_tenant_isolation"]]} =
             Repo.query!("SELECT policyname FROM pg_policies WHERE tablename = 'upgrade_notes'")

    assert %{rows: [[1]]} =
             Repo.query!("""
             SELECT count(*) FROM pg_indexes
             WHERE tablename = 'upgrade_notes' AND indexdef LIKE '%(workspace_id)%'
             """)

    # Isolation really holds for the app's role.
    Repo.query!("ALTER ROLE #{Dwarpal.Migration.app_role()} NOLOGIN")

    {:ok, seen} =
      Repo.transaction(fn ->
        Repo.query!("SET LOCAL ROLE #{Dwarpal.Migration.app_role()}")
        Repo.query!("SELECT set_config('app.workspace_id', $1, true)", [ana_ws.id])
        %{rows: rows} = Repo.query!("SELECT body FROM upgrade_notes ORDER BY body")
        List.flatten(rows)
      end)

    assert seen == ["ana-1", "ana-2"]

    # Renaming and creating work with no surrounding transaction (outside the
    # test sandbox, with row-level security off, there is none).
    {:ok, scope} = Workspaces.load_scope(ana, ana_ws.slug)
    assert {:ok, %{slug: "ana-co"}} = Workspaces.update_workspace(scope, %{slug: "ana-co"})
    assert {:ok, _} = Workspaces.create_workspace(ana, %{name: "Second", slug: "second"})

    ## 6. And it can be undone.
    Ecto.Migrator.run(Repo, everything ++ [{@notes, CreateNotes}, {@adopt, AdoptNotes}], :down,
      to: @adopt,
      log: false
    )

    assert %{rows: []} =
             Repo.query!("""
             SELECT 1 FROM information_schema.columns
             WHERE table_name = 'upgrade_notes' AND column_name = 'workspace_id'
             """)

    assert %{rows: []} =
             Repo.query!("SELECT 1 FROM pg_policies WHERE tablename = 'upgrade_notes'")
  end
end
