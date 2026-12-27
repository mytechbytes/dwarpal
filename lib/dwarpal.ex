defmodule Dwarpal do
  @moduledoc """
  Dwarpal gives a Phoenix app sign-in, workspaces (tenants), roles and
  data isolation.

  Dwarpal owns who the user is, which workspace they are in and what they
  may do. Business data and rules stay in the host app.

  Behaviour is set through `config :dwarpal` and validated at boot; see
  `Dwarpal.Config`.

  ## Permission checks

  Permissions come from the roles on the user's membership and are held in the
  `Dwarpal.Scope`, so a check never queries the database (RP-03).

      Dwarpal.can?(scope, "invoice:create")
      Dwarpal.authorize!(scope, "invoice:delete")   # raises a 403

  ## Apps without workspaces

  In an app with no workspaces (`Dwarpal.Tenancy` `:none`) the scope has a
  user and no workspace. `can?/2` is then always `false`: workspace roles live
  on a membership, and there is none. Use platform roles instead, with
  `platform_can?/2` and `platform_authorize!/2`, and the `Dwarpal.Platform`
  roles you define (`platform_admin`, `support`, or your own). Data that belongs
  to a person is filtered with `Dwarpal.Query.owned/3`.

  To guard a whole route, see `Dwarpal.Workspaces.Plugs.require_permission/2`
  and the `:require_permission` hook in `Dwarpal.Auth.LiveHooks`. To show or
  hide part of a page, see `Dwarpal.Components.can/1`.
  """

  alias Dwarpal.{ForbiddenError, Scope}

  @doc """
  True when the scope holds the workspace permission. Anonymous scopes and
  scopes outside a workspace hold none.
  """
  @spec can?(Scope.t() | nil, String.t()) :: boolean()
  def can?(%Scope{} = scope, permission) when is_binary(permission),
    do: Scope.in_workspace?(scope) and Scope.permitted?(scope, permission)

  def can?(_scope, permission) when is_binary(permission), do: false

  @doc """
  Returns `:ok` when the scope holds the permission, and raises
  `Dwarpal.ForbiddenError` (a 403) when it does not.
  """
  @spec authorize!(Scope.t() | nil, String.t()) :: :ok
  def authorize!(scope, permission) do
    if can?(scope, permission) do
      :ok
    else
      Dwarpal.Telemetry.permission_denied(scope, permission)
      raise ForbiddenError, permission: permission
    end
  end

  @doc """
  True when the scope holds the platform permission (RP-06). Platform roles are
  separate from workspace roles and give no access to a workspace's data.
  """
  @spec platform_can?(Scope.t() | nil, String.t()) :: boolean()
  # A single sign-on session opens one workspace, not the platform, for someone
  # who has other workspaces.
  def platform_can?(%Scope{user: %{credential_lock: :sso}}, permission)
      when is_binary(permission),
      do: false

  def platform_can?(%Scope{} = scope, permission) when is_binary(permission),
    do: Scope.signed_in?(scope) and Scope.platform_permitted?(scope, permission)

  def platform_can?(_scope, permission) when is_binary(permission), do: false

  @doc "Like `authorize!/2`, for platform permissions."
  @spec platform_authorize!(Scope.t() | nil, String.t()) :: :ok
  def platform_authorize!(scope, permission) do
    if platform_can?(scope, permission) do
      :ok
    else
      Dwarpal.Telemetry.permission_denied(scope, permission)
      raise ForbiddenError, permission: permission
    end
  end
end
