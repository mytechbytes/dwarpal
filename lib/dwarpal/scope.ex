defmodule Dwarpal.Scope do
  @moduledoc """
  The per-request struct holding the user, workspace, membership and
  permissions (HI-02).

  Host apps pass the scope to their contexts and read it from the
  `current_scope` assign. Permissions are held in memory as a `MapSet`, so a
  permission check never queries the database.

  A scope may have a user and no workspace: that is the normal scope of an app
  without workspaces, and of a signed-in user before they pick one. It holds no
  workspace permissions, but its platform permissions (from the user's platform
  roles) work as everywhere. See `Dwarpal.Tenancy`.

  While a platform operator is impersonating someone (AD-03), `user` is the
  person being viewed and `impersonator` is the operator doing the viewing;
  `impersonating?/1` is true. Permission checks run against `user`, so the
  operator sees exactly what that person sees. See `Dwarpal.Impersonation`.
  """

  @type t :: %__MODULE__{
          user: term() | nil,
          service: term() | nil,
          workspace: term() | nil,
          membership: term() | nil,
          impersonator: term() | nil,
          permissions: MapSet.t(String.t()) | :all,
          platform_permissions: MapSet.t(String.t()) | :all,
          apps: MapSet.t(String.t()) | :all
        }

  defstruct user: nil,
            service: nil,
            workspace: nil,
            membership: nil,
            impersonator: nil,
            permissions: MapSet.new(),
            platform_permissions: MapSet.new(),
            apps: MapSet.new(),
            unread_notifications: nil,
            features_revision: 0

  @doc """
  Builds a scope from a keyword list or map.

  `:permissions` may be any enumerable of strings. `:apps` is the ids of the
  apps that are on in the workspace, or `:all`; without it, the apps that are on
  by default (see `Dwarpal.Apps`).
  """
  @spec new(Enumerable.t()) :: t()
  def new(attrs \\ []) do
    attrs = Map.new(attrs)

    %__MODULE__{
      user: Map.get(attrs, :user),
      service: Map.get(attrs, :service),
      workspace: Map.get(attrs, :workspace),
      membership: Map.get(attrs, :membership),
      permissions: attrs |> Map.get(:permissions, []) |> to_permissions(),
      apps: attrs |> Map.get_lazy(:apps, &Dwarpal.Apps.default_ids/0) |> to_apps(),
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

  defp to_apps(:all), do: :all
  defp to_apps(apps), do: apps |> Enum.map(&to_string/1) |> MapSet.new()

  defp to_permissions(:all), do: :all
  defp to_permissions(permissions), do: MapSet.new(permissions)

  @doc """
  Builds the scope for a user inside a workspace. The permissions are the
  union of the membership's roles (see `Dwarpal.Permissions`). `custom` is the
  workspace's custom roles as `%{name => [permission]}` (RP-08); pass it so a
  member holding a custom role gets its permissions.
  """
  @spec for_membership(term(), term(), %{roles: [String.t()]}, %{String.t() => [String.t()]}) ::
          t()
  def for_membership(user, workspace, %{roles: roles} = membership, custom \\ %{}) do
    new(
      user: user,
      workspace: workspace,
      membership: membership,
      permissions: Dwarpal.Permissions.for_roles(roles, custom)
    )
  end

  @doc "Builds the scope for a user. `nil` gives an anonymous scope."
  @spec for_user(term() | nil) :: t()
  def for_user(nil), do: new()
  def for_user(user), do: new(user: user)

  @doc """
  Builds the scope for a service token (TK-02). The service is the principal;
  there is no user. Used by `Dwarpal.Auth.fetch_api_token/2`.
  """
  @spec for_service(term()) :: t()
  def for_service(service), do: new(service: service)

  @doc "True when the scope has a signed-in user."
  @spec signed_in?(t()) :: boolean()
  def signed_in?(%__MODULE__{user: user}), do: user != nil

  @doc """
  True when the scope is a platform operator impersonating someone (AD-03). The
  operator is `impersonator`; the person being viewed is `user`.
  """
  @spec impersonating?(t()) :: boolean()
  def impersonating?(%__MODULE__{impersonator: impersonator}), do: impersonator != nil

  @doc """
  True when the scope has an authenticated principal — a signed-in user (a
  browser session or a user API token) or a service token. Browser code wants
  `signed_in?/1`; an API pipeline that also accepts service tokens wants this.
  """
  @spec authenticated?(t()) :: boolean()
  def authenticated?(%__MODULE__{user: user, service: service}),
    do: user != nil or service != nil

  @doc "True when the scope is inside a workspace."
  @spec in_workspace?(t()) :: boolean()
  def in_workspace?(%__MODULE__{workspace: workspace}), do: workspace != nil

  @doc "True when the scope holds the given platform permission string."
  @spec platform_permitted?(t(), String.t()) :: boolean()
  def platform_permitted?(%__MODULE__{platform_permissions: :all}, _permission), do: true

  def platform_permitted?(%__MODULE__{platform_permissions: permissions}, permission),
    do: MapSet.member?(permissions, permission)

  @doc """
  True when the scope holds the given permission string. A permission owned by
  an app (see `Dwarpal.Apps`) also needs that app to be on in the workspace.
  """
  @spec permitted?(t(), String.t()) :: boolean()
  def permitted?(%__MODULE__{} = scope, permission) do
    held?(scope.permissions, permission) and owner_enabled?(scope, permission)
  end

  defp held?(:all, _permission), do: true
  defp held?(permissions, permission), do: MapSet.member?(permissions, permission)

  defp owner_enabled?(scope, permission) do
    case Dwarpal.Apps.owner(permission) do
      nil -> true
      app -> app_enabled?(scope, app)
    end
  end

  @doc "True when the app (an id string) is on in the scope's workspace."
  @spec app_enabled?(t(), String.t()) :: boolean()
  def app_enabled?(%__MODULE__{apps: :all}, _app), do: true
  def app_enabled?(%__MODULE__{apps: apps}, app), do: MapSet.member?(apps, app)
end
