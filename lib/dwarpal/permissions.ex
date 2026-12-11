defmodule Dwarpal.Permissions do
  @moduledoc """
  Turns role names into permissions, using the roles in
  `config :dwarpal, :roles` (RP-01, RP-02).

  A role is either `:all` (every permission) or a list of permission strings.
  A membership can hold several roles, and its permissions are their union.
  Roles that are no longer in the config grant nothing.
  """

  @doc """
  The permissions of a list of role names: `:all` when any role is `:all`,
  otherwise a `MapSet` of permission strings.
  """
  @spec for_roles([String.t()]) :: MapSet.t(String.t()) | :all
  def for_roles(roles) when is_list(roles) do
    table =
      Map.new(Dwarpal.Config.get(:roles), fn {name, perms} -> {Atom.to_string(name), perms} end)

    roles
    |> Enum.map(&Map.get(table, &1, []))
    |> Enum.reduce_while(MapSet.new(), fn
      :all, _acc -> {:halt, :all}
      permissions, acc -> {:cont, MapSet.union(acc, MapSet.new(permissions))}
    end)
  end

  @doc "The role names defined in config."
  @spec role_names() :: [String.t()]
  def role_names, do: Dwarpal.Config.get(:roles) |> Keyword.keys() |> Enum.map(&Atom.to_string/1)
end
