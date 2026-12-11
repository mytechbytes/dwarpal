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
    create_identities
    link_last_workspace
    users_lockout
    users_platform_roles
    users_session_details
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
