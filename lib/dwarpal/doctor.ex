defmodule Dwarpal.Doctor do
  @moduledoc """
  Checks a running app for the mistakes that go unnoticed: a database role that
  skips row security, a workspace table without it, secrets under an old key,
  rate limits that see only the proxy.

  `mix dwarpal.doctor` prints the result. In a release, call `run/0` from
  `bin/my_app rpc`; it only reads.
  """

  alias Dwarpal.Crypto
  alias Dwarpal.Tenancy

  @type status :: :ok | :warning | :error | :skipped
  @type finding :: {check :: String.t(), status(), message :: String.t()}

  @doc "Runs every check."
  @spec run() :: [finding()]
  def run do
    for {name, check} <- [
          {"Migrations", &migrations/0},
          {"Database role", &database_role/0},
          {"Row-level security", &row_security/0},
          {"Encryption key", &encryption/0},
          {"Client address", &client_address/0},
          {"Email", &mail/0}
        ] do
      {status, message} =
        try do
          check.()
        rescue
          error -> {:error, "could not be checked: " <> Exception.message(error)}
        end

      {name, status, message}
    end
  end

  defp migrations do
    path = Ecto.Migrator.migrations_path(repo())

    if File.dir?(path),
      do: compare_migrations(File.ls!(path), path),
      else: {:skipped, "no migrations folder here"}
  end

  defp compare_migrations(files, path) do
    missing =
      for name <- shipped(),
          not Enum.any?(files, &String.ends_with?(&1, "_#{name}.exs")),
          do: name

    pending =
      for {:down, _version, name} <- Ecto.Migrator.migrations(repo(), path),
          do: name

    cond do
      missing != [] ->
        {:error,
         "not copied: #{Enum.join(missing, ", ")}. Run mix dwarpal.gen.migrations, " <>
           "then mix ecto.migrate"}

      pending != [] ->
        {:error, "#{length(pending)} not run yet. Run mix ecto.migrate"}

      true ->
        {:ok, "all copied and run"}
    end
  end

  defp shipped do
    core =
      for source <- Dwarpal.Migrations.files(Tenancy.current()),
          do: "dwarpal_#{Dwarpal.Migrations.slug(source)}"

    if Dwarpal.Departments.enabled?() do
      core ++
        for source <- Dwarpal.Migrations.feature_files(:departments),
            do: Dwarpal.Migrations.feature_slug(:departments, source)
    else
      core
    end
  end

  defp database_role do
    cond do
      not Tenancy.workspaces?(Tenancy.current()) ->
        {:skipped, "no workspaces, so no row-level security"}

      not Dwarpal.Config.get([:rls, :enabled]) ->
        {:warning,
         "rls: [enabled: true] is not set, so only the queries keep workspaces apart. " <>
           "See Dwarpal.Migration"}

      true ->
        check_role()
    end
  end

  defp check_role do
    [[name, skips?]] =
      rows("""
      SELECT rolname::text, rolsuper OR rolbypassrls FROM pg_roles WHERE rolname = current_user
      """)

    # An owner is let past the policies unless they are forced on it.
    [[owned]] =
      rows("""
      SELECT count(*) FROM pg_class
      WHERE relkind IN ('r', 'p') AND relrowsecurity AND NOT relforcerowsecurity
        AND pg_has_role(current_user, relowner, 'USAGE')
      """)

    cond do
      skips? ->
        {:error, "#{name} is a superuser or has BYPASSRLS, so row-level security does nothing"}

      owned > 0 ->
        {:error, "#{name} owns #{owned} table(s) with row security, which the owner skips"}

      true ->
        {:ok, "#{name} is held by the policies"}
    end
  end

  defp row_security do
    if Tenancy.workspaces?(Tenancy.current()) do
      unprotected =
        rows("""
        SELECT n.nspname || '.' || c.relname FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        JOIN pg_attribute a ON a.attrelid = c.oid
          AND a.attname = 'workspace_id' AND NOT a.attisdropped
        WHERE c.relkind IN ('r', 'p') AND NOT c.relispartition
          AND n.nspname NOT IN ('pg_catalog', 'information_schema')
          AND n.nspname NOT LIKE 'pg\\_%'
          AND (NOT c.relrowsecurity
               OR NOT EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = c.oid))
        ORDER BY 1
        """)

      case List.flatten(unprotected) do
        [] ->
          {:ok, "on every table with a workspace_id"}

        tables ->
          {:error,
           "off, or without a policy, on #{Enum.join(tables, ", ")}. " <>
             "Use Dwarpal.Migration.enable_rls/2"}
      end
    else
      {:skipped, "no workspaces"}
    end
  end

  defp encryption do
    if Crypto.configured?() do
      case Crypto.Rotation.check() do
        %{unreadable: n} when n > 0 ->
          {:error, "#{n} stored secret(s) fit no configured key"}

        %{moved: n} when n > 0 ->
          {:warning, "#{n} secret(s) are under an earlier key. Run mix dwarpal.encryption.rotate"}

        %{current: n} ->
          {:ok, "set; #{n} stored secret(s) readable"}
      end
    else
      {:warning, "encryption_key is not set, so two-factor, single sign-on and webhooks are off"}
    end
  end

  # Read from the endpoint's source, which a release does not have.
  defp client_address do
    endpoint = Dwarpal.Config.get(:endpoint)
    source = endpoint && Code.ensure_loaded?(endpoint) && endpoint.module_info(:compile)[:source]

    cond do
      !source or !File.exists?(to_string(source)) ->
        {:skipped, "the endpoint's source is not here"}

      uses_client_ip?(File.read!(to_string(source))) ->
        {:ok, "the endpoint uses Dwarpal.Plug.ClientIP"}

      true ->
        {:warning,
         "behind a proxy, every visitor shares its address and one rate limit. " <>
           "Add Dwarpal.Plug.ClientIP to the endpoint; without a proxy, ignore this"}
    end
  end

  @doc false
  def uses_client_ip?(source), do: source =~ ~r/^[^#\n]*Dwarpal\.Plug\.ClientIP/m

  defp mail do
    if Dwarpal.Config.get(:mailer),
      do: {:ok, "a mailer is set"},
      else: {:error, "mailer is not set, so no email is sent"}
  end

  defp rows(sql), do: repo().query!(sql).rows
  defp repo, do: Dwarpal.Config.get(:repo)
end
