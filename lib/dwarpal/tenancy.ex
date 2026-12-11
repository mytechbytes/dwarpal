defmodule Dwarpal.Tenancy do
  @moduledoc """
  The three ways an app can use Dwarpal's workspaces.

    * `:none` - identity only: sign-in, sessions, OAuth, audit, rate limits
      and platform roles. No workspace tables, screens or routes.
    * `:personal` - every user has a workspace of their own.
    * `:workspaces` - workspaces that people create, share and switch between,
      with members, invitations and apps. This is the default, and what
      version 0.1 always did.

  The generators (`mix dwarpal.gen.migrations`, `mix dwarpal.gen.ui` and
  `mix dwarpal.install`) take `--tenancy` and copy only what the mode needs.
  """

  @modes [:none, :personal, :workspaces]

  @type t :: :none | :personal | :workspaces

  @doc "Every mode."
  @spec modes() :: [t()]
  def modes, do: @modes

  @doc "The mode used when none is given."
  @spec default() :: t()
  def default, do: :workspaces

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
