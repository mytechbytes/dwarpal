defmodule Dwarpal.Permissions do
  @moduledoc """
  Turns role names into permissions, using the roles in
  `config :dwarpal, :roles` (RP-01, RP-02).

  A role is either `:all` (every permission) or a list of permission strings.
  A membership can hold several roles, and its permissions are their union.
  Roles that are no longer in the config grant nothing.
  """

  @type t :: MapSet.t(String.t()) | :all

  # Permissions Dwarpal itself checks, so they belong in the catalog even if a
  # config role happens not to list them. Kept in step with the schema's
  # `@core_permissions` plus `settings:edit`.
  @dwarpal_permissions Dwarpal.DataTransfer.permissions() ++
                         [
                           "api_keys:manage",
                           "members:manage",
                           "apps:manage",
                           "roles:manage",
                           "settings:edit",
                           "webhooks:manage"
                         ]

  @doc """
  The permissions of a list of workspace role names: `:all` when any role is
  `:all`, otherwise a `MapSet` of permission strings.

  `custom` is a workspace's custom roles as `%{name => [permission]}` (RP-08,
  see `Dwarpal.Roles`); a name in it that is not a config role is resolved from
  it. Config role names always win, but `Dwarpal.Roles` forbids a custom role
  from taking a config name, so the two never overlap.
  """
  @spec for_roles([String.t()], %{String.t() => [String.t()]}) :: t()
  def for_roles(roles, custom \\ %{}) when is_list(roles) and is_map(custom),
    do: resolve(roles, :roles, custom)

  @doc """
  Every permission string that exists — named in any config role, owned by any
  app, or checked by Dwarpal itself. The set a custom role may draw from
  (`Dwarpal.Roles` further limits it to what the author holds). Sorted.
  """
  @spec catalog() :: [String.t()]
  def catalog do
    from_roles =
      Dwarpal.Config.get(:roles)
      |> Enum.flat_map(fn {_name, perms} -> if perms == :all, do: [], else: perms end)

    from_apps = Enum.flat_map(Dwarpal.Apps.registry(), & &1.permissions)

    (@dwarpal_permissions ++ from_roles ++ from_apps) |> Enum.uniq() |> Enum.sort()
  end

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
  @spec describe(%{String.t() => [String.t()]}) :: [
          %{name: String.t(), permissions: :all | [String.t()], custom: boolean()}
        ]
  def describe(custom \\ %{}) do
    config =
      for {name, permissions} <- Dwarpal.Config.get(:roles) do
        %{
          name: Atom.to_string(name),
          permissions: if(permissions == :all, do: :all, else: Enum.sort(permissions)),
          custom: false
        }
      end

    custom_rows =
      for {name, permissions} <- Enum.sort_by(custom, &elem(&1, 0)) do
        %{name: name, permissions: Enum.sort(permissions), custom: true}
      end

    config ++ custom_rows
  end

  @doc "The workspace role names defined in config."
  @spec role_names() :: [String.t()]
  def role_names, do: names(:roles)

  @doc "The platform role names defined in config."
  @spec platform_role_names() :: [String.t()]
  def platform_role_names, do: names(:platform_roles)

  defp names(key), do: Dwarpal.Config.get(key) |> Keyword.keys() |> Enum.map(&Atom.to_string/1)

  defp resolve(roles, config_key, custom \\ %{}) do
    table =
      Dwarpal.Config.get(config_key)
      |> Map.new(fn {name, perms} -> {Atom.to_string(name), perms} end)
      |> Map.merge(custom)

    roles
    |> Enum.map(&Map.get(table, &1, []))
    |> Enum.reduce_while(MapSet.new(), fn
      :all, _acc -> {:halt, :all}
      permissions, acc -> {:cont, MapSet.union(acc, MapSet.new(permissions))}
    end)
  end
end
