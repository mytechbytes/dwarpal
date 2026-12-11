defmodule Dwarpal.Permissions do
  @moduledoc """
  Turns role names into permissions, using the roles in
  `config :dwarpal, :roles` (RP-01, RP-02).

  A role is either `:all` (every permission) or a list of permission strings.
  A membership can hold several roles, and its permissions are their union.
  Roles that are no longer in the config grant nothing.
  """

  @type t :: MapSet.t(String.t()) | :all

  @doc """
  The permissions of a list of workspace role names: `:all` when any role is
  `:all`, otherwise a `MapSet` of permission strings.
  """
  @spec for_roles([String.t()]) :: t()
  def for_roles(roles) when is_list(roles), do: resolve(roles, :roles)

  @doc "Like `for_roles/1`, for platform roles (`config :dwarpal, :platform_roles`)."
  @spec for_platform_roles([String.t()]) :: t()
  def for_platform_roles(roles) when is_list(roles), do: resolve(roles, :platform_roles)

  @doc """
  True when `permissions` grants nothing beyond `allowed`. `:all` is only a
  subset of `:all`. Used so nobody can hand out more than they hold.
  """
  @spec subset?(t(), t()) :: boolean()
  def subset?(_permissions, :all), do: true
  def subset?(:all, _allowed), do: false
  def subset?(permissions, allowed), do: MapSet.subset?(permissions, allowed)

  @doc """
  The workspace roles with what each grants, in config order, for a page that
  explains them: `[%{name: "owner", permissions: :all}, %{name: "viewer", permissions: ["invoice:read"]}]`.
  Permission lists are sorted.
  """
  @spec describe() :: [%{name: String.t(), permissions: :all | [String.t()]}]
  def describe do
    for {name, permissions} <- Dwarpal.Config.get(:roles) do
      %{
        name: Atom.to_string(name),
        permissions: if(permissions == :all, do: :all, else: Enum.sort(permissions))
      }
    end
  end

  @doc "The workspace role names defined in config."
  @spec role_names() :: [String.t()]
  def role_names, do: names(:roles)

  @doc "The platform role names defined in config."
  @spec platform_role_names() :: [String.t()]
  def platform_role_names, do: names(:platform_roles)

  defp names(key), do: Dwarpal.Config.get(key) |> Keyword.keys() |> Enum.map(&Atom.to_string/1)

  defp resolve(roles, config_key) do
    table =
      Map.new(Dwarpal.Config.get(config_key), fn {name, perms} ->
        {Atom.to_string(name), perms}
      end)

    roles
    |> Enum.map(&Map.get(table, &1, []))
    |> Enum.reduce_while(MapSet.new(), fn
      :all, _acc -> {:halt, :all}
      permissions, acc -> {:cont, MapSet.union(acc, MapSet.new(permissions))}
    end)
  end
end
