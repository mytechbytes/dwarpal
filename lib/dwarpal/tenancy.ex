defmodule Dwarpal.Tenancy do
  @moduledoc """
  The three ways an app can use Dwarpal's workspaces.

    * `:none` - identity only: sign-in, sessions, OAuth, audit, rate limits
      and platform roles. No workspace tables, screens or routes.
    * `:personal` - every user has a workspace of their own.
    * `:workspaces` - workspaces that people create, share and switch between,
      with members, invitations and apps. This is the default, and what
      version 0.1 always did.

  Set it with `config :dwarpal, tenancy: :none`. The generators
  (`mix dwarpal.gen.migrations`, `mix dwarpal.gen.ui` and
  `mix dwarpal.install`) copy only what the mode needs: they take `--tenancy`,
  and otherwise use the mode in config.

  ## What each mode changes

    * `:none` - `Dwarpal.Workspaces` and everything built on it raise
      `Dwarpal.TenancyError`. Row-level security is off, since there are no
      tenant tables. Config that needs workspaces (`apps`, `personal_workspace`,
      an explicit `rls: [enabled: true]`) is refused at boot.
    * `:personal` - every user has a workspace of their own, created when their
      email is verified (whatever `workspace.personal_workspace` says), and found
      without anything in the URL: the default resolver is
      `Dwarpal.Workspaces.Resolver.Personal`. Dwarpal has no screens for it,
      since a personal workspace has no members to manage: the generators copy
      only the account screens, and `dwarpal_routes(:personal)` has no workspace
      routes. Your own pages use `fetch_current_workspace` and the scope.
    * `:workspaces` - as before. `workspace.personal_workspace` decides whether
      users also get a personal workspace.
  """

  @modes [:none, :personal, :workspaces]

  @type t :: :none | :personal | :workspaces

  @doc "Every mode."
  @spec modes() :: [t()]
  def modes, do: @modes

  @doc "The mode used when none is given."
  @spec default() :: t()
  def default, do: :workspaces

  @doc "The mode set in config (`config :dwarpal, tenancy: ...`)."
  @spec current() :: t()
  def current, do: Dwarpal.Config.get(:tenancy)

  @doc """
  The mode named in the host app's config, read straight from the application
  environment without starting Dwarpal. For the generators. Falls back to the
  default.
  """
  @spec configured() :: t()
  def configured do
    case Application.get_env(:dwarpal, :tenancy) do
      nil -> default()
      mode -> parse!(mode)
    end
  end

  @doc """
  Whether new users get a personal workspace: always with `:personal`, never
  with `:none`, and with `:workspaces` when `workspace.personal_workspace` is on.
  """
  @spec personal_workspace?() :: boolean()
  def personal_workspace? do
    case current() do
      :personal -> true
      :none -> false
      :workspaces -> Dwarpal.Config.get([:workspace, :personal_workspace])
    end
  end

  @doc """
  Raises `Dwarpal.TenancyError` unless the app uses workspaces. Call it before
  anything that reads a workspace table.
  """
  @spec require_workspaces!() :: :ok
  def require_workspaces! do
    if workspaces?(current()), do: :ok, else: raise(Dwarpal.TenancyError)
  end

  @doc """
  Whether Dwarpal's own workspace screens (picker, members, invitations,
  roles, apps) and their routes belong to the mode: only `:workspaces`.
  """
  @spec workspace_screens?(t()) :: boolean()
  def workspace_screens?(mode) when mode in @modes, do: mode == :workspaces

  @doc """
  Whether the mode uses workspaces at all (every mode but `:none`).
  """
  @spec workspaces?(t()) :: boolean()
  def workspaces?(:none), do: false
  def workspaces?(mode) when mode in @modes, do: true

  @doc """
  Reads a mode from a command-line value or an atom. Raises `ArgumentError`
  for anything else.
  """
  @spec parse!(String.t() | atom()) :: t()
  def parse!(mode) when mode in @modes, do: mode

  def parse!(mode) when is_binary(mode) do
    case Enum.find(@modes, &(Atom.to_string(&1) == mode)) do
      nil -> raise ArgumentError, invalid(mode)
      found -> found
    end
  end

  def parse!(other), do: raise(ArgumentError, invalid(other))

  defp invalid(value) do
    "unknown tenancy #{inspect(value)}. Use #{Enum.map_join(@modes, ", ", &Atom.to_string/1)}."
  end
end
