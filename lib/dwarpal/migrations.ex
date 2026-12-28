defmodule Dwarpal.Migrations do
  @moduledoc """
  Dwarpal's shipped migrations.

  Migrations are plain Ecto migration files kept under `priv/migrations/`,
  one folder per schema version. `mix dwarpal.gen.migrations` copies them into
  the host app so the app owns them; they are never run from the library.
  """

  @source_prefix "Dwarpal.Migrations."

  # What an app with no workspaces needs. Everything else is tenancy. A few of
  # these keep a `workspace` name from version 0.1.0, because a copied migration
  # is found again by its name.
  @core ~w(
    create_accounts
    create_feature_flags
    create_identities
    create_settings
    create_usage_counters
    link_last_workspace
    service_tokens
    users_api_tokens
    users_api_tokens_family
    users_deletion_schedule
    users_lockout
    users_metadata
    users_notifications
    users_optional_time_zone_and_email
    users_passkeys
    users_platform_roles
    users_session_details
    users_session_last_used
    users_session_proof
    users_suspension
    users_two_factor
    users_two_factor_guard
    workspace_audit_events
  )

  @doc """
  Absolute paths of the shipped migrations, in the order they must run.

  The argument is the tenancy mode (`Dwarpal.Tenancy`). With `:none` only the
  core migrations are listed: accounts, identities, sessions, lockout,
  platform roles and the audit log. The other modes list everything.
  """
  @spec files(Dwarpal.Tenancy.t()) :: [Path.t()]
  def files(tenancy \\ Dwarpal.Tenancy.default()) do
    all =
      :dwarpal
      |> :code.priv_dir()
      |> Path.join("migrations/*/*.exs")
      |> Path.wildcard()
      |> Enum.sort()

    if Dwarpal.Tenancy.workspaces?(tenancy) do
      all
    else
      Enum.filter(all, &(name(&1) in @core))
    end
  end

  @doc """
  The timestamp, in Gregorian seconds, for the first migration to copy: now, or
  one second after the newest of `file_names` (migration files already in the
  folder), so migrations copied by a later run always sort after the ones
  copied before. Names that do not start with a 14-digit timestamp are ignored.
  """
  @spec base_seconds([String.t()]) :: non_neg_integer()
  def base_seconds(file_names) do
    now = :calendar.datetime_to_gregorian_seconds(:calendar.universal_time())

    newest =
      for file <- file_names,
          [stamp] <- [Regex.run(~r/\A\d{14}(?=_)/, file)],
          {:ok, naive} <- [NaiveDateTime.from_iso8601(iso(stamp))],
          do: naive |> NaiveDateTime.to_erl() |> :calendar.datetime_to_gregorian_seconds()

    Enum.max([now | Enum.map(newest, &(&1 + 1))])
  end

  defp iso(<<y::binary-4, m::binary-2, d::binary-2, hh::binary-2, mm::binary-2, ss::binary-2>>),
    do: "#{y}-#{m}-#{d}T#{hh}:#{mm}:#{ss}Z"

  # Features copied into the app as source (`mix dwarpal.gen.departments`). Their
  # migrations are not part of `files/1`: they are copied only with the feature,
  # in this order (a later one points at an earlier one).
  @feature_migrations %{
    departments:
      ~w(create_departments add_member_manager create_department_roles create_department_memberships
         add_department_granted_roles)
  }

  @doc """
  The migrations of a feature that lives in your app as source, in the order
  they must run. See `mix dwarpal.gen.departments`.
  """
  @spec feature_files(atom()) :: [Path.t()]
  def feature_files(feature) do
    for name <- Map.fetch!(@feature_migrations, feature) do
      :dwarpal
      |> :code.priv_dir()
      |> Path.join("migrations/features/#{feature}/#{name}.exs")
    end
  end

  @doc "The file-name slug of a feature migration: `departments_create_departments`."
  @spec feature_slug(atom(), Path.t()) :: String.t()
  def feature_slug(feature, file), do: "#{feature}_#{name(file)}"

  @doc """
  A feature migration with its module renamed under the host repo, for example
  `MyApp.Repo.Migrations.DepartmentsCreateDepartments`.
  """
  @spec render_feature(atom(), Path.t(), module()) :: String.t()
  def render_feature(feature, file, repo) do
    camel = feature |> to_string() |> Macro.camelize()
    original = "#{@source_prefix}Features.#{camel}.#{Macro.camelize(name(file))}"
    renamed = "#{inspect(repo)}.Migrations.#{camel}#{Macro.camelize(name(file))}"

    file |> File.read!() |> String.replace("defmodule #{original} do", "defmodule #{renamed} do")
  end

  @doc "The migration's short name, such as `create_accounts`."
  @spec name(Path.t()) :: String.t()
  def name(file), do: file |> Path.basename() |> Path.rootname()

  @doc "The file-name slug, including the schema version: `v1_create_accounts`."
  @spec slug(Path.t()) :: String.t()
  def slug(file), do: "#{version(file)}_#{name(file)}"

  defp version(file), do: file |> Path.dirname() |> Path.basename()

  @doc """
  Returns the migration source with its module renamed under the host repo,
  for example `MyApp.Repo.Migrations.DwarpalV1CreateAccounts`.
  """
  @spec render(Path.t(), module()) :: String.t()
  def render(file, repo) do
    version = file |> version() |> String.upcase()
    short = name(file) |> Macro.camelize()
    original = "#{@source_prefix}#{version}.#{short}"
    renamed = "#{inspect(repo)}.Migrations.Dwarpal#{version}#{short}"

    file |> File.read!() |> String.replace("defmodule #{original} do", "defmodule #{renamed} do")
  end
end
