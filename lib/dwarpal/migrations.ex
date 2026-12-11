defmodule Dwarpal.Migrations do
  @moduledoc """
  Dwarpal's shipped migrations.

  Migrations are plain Ecto migration files kept under `priv/migrations/`,
  one folder per schema version. `mix dwarpal.gen.migrations` copies them into
  the host app so the app owns them; they are never run from the library.
  """

  @source_prefix "Dwarpal.Migrations."

  @doc "Absolute paths of every shipped migration, in the order they must run."
  @spec files() :: [Path.t()]
  def files do
    :dwarpal
    |> :code.priv_dir()
    |> Path.join("migrations/*/*.exs")
    |> Path.wildcard()
    |> Enum.sort()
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
