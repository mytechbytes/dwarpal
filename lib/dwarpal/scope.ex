defmodule Dwarpal.Scope do
  @moduledoc """
  The per-request struct holding the user, workspace, membership and
  permissions (HI-02).

  Host apps pass the scope to their contexts and read it from the
  `current_scope` assign. Permissions are held in memory as a `MapSet`, so a
  permission check never queries the database.

  User, workspace and membership are plain terms until those schemas exist.
  """

  @type t :: %__MODULE__{
          user: term() | nil,
          workspace: term() | nil,
          membership: term() | nil,
          permissions: MapSet.t(String.t()) | :all,
          platform_permissions: MapSet.t(String.t()) | :all
        }

  defstruct user: nil,
            workspace: nil,
            membership: nil,
            permissions: MapSet.new(),
            platform_permissions: MapSet.new()

  @doc """
  Builds a scope from a keyword list or map.

  `:permissions` may be any enumerable of strings.
  """
  @spec new(Enumerable.t()) :: t()
  def new(attrs \\ []) do
    attrs = Map.new(attrs)

    %__MODULE__{
      user: Map.get(attrs, :user),
      workspace: Map.get(attrs, :workspace),
      membership: Map.get(attrs, :membership),
      permissions: attrs |> Map.get(:permissions, []) |> to_permissions(),
      platform_permissions:
        case Map.fetch(attrs, :platform_permissions) do
          {:ok, permissions} -> to_permissions(permissions)
          :error -> platform_permissions(Map.get(attrs, :user))
        end
    }
  end

  # Platform permissions come from the user's platform roles, so they follow
  # the user into every workspace without being part of any membership.
  defp platform_permissions(%{platform_roles: roles}) when is_list(roles),
    do: Dwarpal.Permissions.for_platform_roles(roles)

  defp platform_permissions(_user), do: MapSet.new()

  defp to_permissions(:all), do: :all
  defp to_permissions(permissions), do: MapSet.new(permissions)

  @doc """
  Builds the scope for a user inside a workspace. The permissions are the
  union of the membership's roles (see `Dwarpal.Permissions`).
  """
  @spec for_membership(term(), term(), %{roles: [String.t()]}) :: t()
  def for_membership(user, workspace, %{roles: roles} = membership) do
    new(
      user: user,
      workspace: workspace,
      membership: membership,
      permissions: Dwarpal.Permissions.for_roles(roles)
    )
  end

  @doc "Builds the scope for a user. `nil` gives an anonymous scope."
  @spec for_user(term() | nil) :: t()
  def for_user(nil), do: new()
  def for_user(user), do: new(user: user)

  @doc "True when the scope has a signed-in user."
  @spec signed_in?(t()) :: boolean()
  def signed_in?(%__MODULE__{user: user}), do: user != nil

  @doc "True when the scope is inside a workspace."
  @spec in_workspace?(t()) :: boolean()
  def in_workspace?(%__MODULE__{workspace: workspace}), do: workspace != nil

  @doc "True when the scope holds the given platform permission string."
  @spec platform_permitted?(t(), String.t()) :: boolean()
  def platform_permitted?(%__MODULE__{platform_permissions: :all}, _permission), do: true

  def platform_permitted?(%__MODULE__{platform_permissions: permissions}, permission),
    do: MapSet.member?(permissions, permission)

  @doc "True when the scope holds the given permission string."
  @spec permitted?(t(), String.t()) :: boolean()
  def permitted?(%__MODULE__{permissions: :all}, _permission), do: true

  def permitted?(%__MODULE__{permissions: permissions}, permission) do
    MapSet.member?(permissions, permission)
  end
end
