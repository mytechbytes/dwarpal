defmodule Dwarpal.Migration do
  @moduledoc """
  Migration helpers for tenant tables (WS-12, WS-14). Call them from the host
  app's own migrations.

      defmodule MyApp.Repo.Migrations.CreateInvoices do
        use Ecto.Migration

        def up do
          create table(:invoices, primary_key: false) do
            add :id, :binary_id, primary_key: true
            add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
            add :number, :string, null: false
            timestamps()
          end

          # Unique per workspace, not across all workspaces (WS-14).
          Dwarpal.Migration.tenant_unique_index(:invoices, [:number])
          Dwarpal.Migration.enable_rls(:invoices)
        end

        def down do
          Dwarpal.Migration.disable_rls(:invoices)
          drop table(:invoices)
        end
      end

  ## The database role

  Postgres does not apply row-level security to superusers or to the role that
  owns a table. So the app needs two roles: the one that runs migrations (the
  owner), and a plain one it connects as at runtime. Dwarpal's own migration
  creates the runtime role, named by `rls.db_role` (default `app_user`), and
  grants it access to the tables. Give it a password and use it for the Repo:

      ALTER ROLE app_user WITH LOGIN PASSWORD '...';

  Tables created later are granted to it automatically.
  """

  import Ecto.Migration

  @policy "dwarpal_tenant_isolation"
  @identifier ~r/\A[a-z_][a-z0-9_]*\z/

  # `NULLIF` turns the empty string a finished transaction leaves behind into
  # NULL, which matches no row, instead of a failed cast.
  @workspace_expr "NULLIF(current_setting('app.workspace_id', true), '')::uuid"
  @system_expr "current_setting('app.system', true) = 'on'"

  @doc "A foreign key to the workspaces table, for a `workspace_id` column."
  def workspace_reference(opts \\ []) do
    references(:dwarpal_workspaces, [type: :uuid, on_delete: :delete_all] ++ opts)
  end

  @doc """
  A unique index that includes `workspace_id`, so a value need only be unique
  inside one workspace. Options are passed to `unique_index/3`.
  """
  def tenant_unique_index(table, columns, opts \\ []) when is_list(columns) do
    create unique_index(table, [:workspace_id | columns], opts)
  end

  @doc """
  Turns on row-level security for `table` and adds a policy that only lets a
  workspace see and write its own rows.

  Options:

    * `:column` - the column that holds the workspace id. Default `:workspace_id`.
    * `:system` - also let Dwarpal's system context (`Dwarpal.Tenant.system/1`)
      through. Only for Dwarpal's own tables. Default `false`.
    * `:force` - also apply the policy to the table's owner. Default `false`.
      Turn it on only if migrations and seeds do not need to read across
      workspaces.
  """
  def enable_rls(table, opts \\ []) do
    column = opts |> Keyword.get(:column, :workspace_id) |> identifier!()
    table = identifier!(table)
    check = condition(column, opts[:system])

    execute(
      "ALTER TABLE #{table} ENABLE ROW LEVEL SECURITY",
      "ALTER TABLE #{table} DISABLE ROW LEVEL SECURITY"
    )

    if opts[:force] do
      execute(
        "ALTER TABLE #{table} FORCE ROW LEVEL SECURITY",
        "ALTER TABLE #{table} NO FORCE ROW LEVEL SECURITY"
      )
    end

    execute(
      "CREATE POLICY #{@policy} ON #{table} USING (#{check}) WITH CHECK (#{check})",
      "DROP POLICY #{@policy} ON #{table}"
    )
  end

  @doc "Removes what `enable_rls/2` added. For a migration's `down`."
  def disable_rls(table, _opts \\ []) do
    table = identifier!(table)

    execute("DROP POLICY IF EXISTS #{@policy} ON #{table}")
    execute("ALTER TABLE #{table} NO FORCE ROW LEVEL SECURITY")
    execute("ALTER TABLE #{table} DISABLE ROW LEVEL SECURITY")
  end

  @doc "Creates the runtime database role, if it is not there yet."
  def create_app_role(role \\ app_role()) do
    role = identifier!(role)

    execute(
      """
      DO $$
      BEGIN
        IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '#{role}') THEN
          CREATE ROLE #{role} NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
        END IF;
      END
      $$
      """,
      "DROP ROLE IF EXISTS #{role}"
    )
  end

  @doc """
  Lets the runtime role read and write every table, now and for tables the
  migration role creates later.
  """
  def grant_app_role(role \\ app_role()) do
    role = identifier!(role)

    # One statement per call: the driver rejects several in one string.
    [
      "GRANT USAGE ON SCHEMA public TO #{role}",
      "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO #{role}",
      "GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO #{role}",
      "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO #{role}",
      "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO #{role}"
    ]
    |> Enum.each(&execute/1)
  end

  @doc """
  The runtime role's name. Read straight from the application environment,
  because migrations can run before Dwarpal has started.
  """
  def app_role do
    :dwarpal |> Application.get_env(:rls, []) |> Keyword.get(:db_role, "app_user")
  end

  defp condition(column, system?) do
    base = "#{column} = #{@workspace_expr}"
    if system?, do: "#{base} OR #{@system_expr}", else: base
  end

  # These values go into SQL text, so only plain names are allowed.
  defp identifier!(value) do
    name = to_string(value)

    if Regex.match?(@identifier, name),
      do: name,
      else: raise(ArgumentError, "not a plain SQL name: #{inspect(value)}")
  end
end
