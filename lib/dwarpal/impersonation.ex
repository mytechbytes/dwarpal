defmodule Dwarpal.Impersonation do
  @moduledoc """
  Letting a platform operator view the app as another user, for support (AD-03).

  The feature is off until you turn it on with the `impersonation.enabled`
  setting (`Dwarpal.Settings`), and starting one needs the platform permission
  `platform_users:impersonate`, which `platform_admin` holds and which the
  default `support` role is also given. See `Dwarpal.Platform`.

  An impersonation is an overlay on the operator's own session, not a new
  sign-in: the operator stays authenticated as themselves, and a small, signed
  record in the session cookie says who they are viewing and until when. So
  there is no server-side state to keep in step across nodes, and leaving an
  impersonation (`Dwarpal.Auth.stop_impersonating/1`) restores the operator at
  once. Each one is time-limited (`impersonation.ttl_seconds`, default 30
  minutes); once it lapses the operator is simply themselves again. A LiveView
  page still open then is reloaded (see `Dwarpal.Auth.LiveHooks`), as it is,
  with `pubsub` set, when the view is stopped from another tab, the operator
  loses the permission or the feature is turned off. Turning it off ends the
  views already running.

  While it is active `current_scope.user` is the person being viewed and
  `current_scope.impersonator` is the operator, so every permission check runs
  as that person (`Dwarpal.Scope.impersonating?/1`). Both starting and leaving
  are written to the audit log (`user.impersonation_started`,
  `user.impersonation_stopped`), and `Dwarpal.Components.impersonation_banner/1`
  shows a banner on every page so the operator always knows.

  While viewing as someone, nothing that changes how they sign in works:
  password, email, two-factor, passkeys, API tokens, linked providers and
  account deletion are refused by the functions themselves, whether or not
  re-authentication is on. `current_scope.user` carries `credential_lock: :impersonation`
  for that, so pass it on as it is rather than reloading the user.

  You do not call this module directly to start or leave an impersonation; the
  plug helpers `Dwarpal.Auth.impersonate/2` and
  `Dwarpal.Auth.stop_impersonating/1` do that on the connection. This module
  holds the gating and the session logic they build on.
  """

  alias Dwarpal.{Accounts, Scope}
  alias Dwarpal.Accounts.User

  @session_key "dwarpal_impersonation"
  @permission "platform_users:impersonate"

  @doc "The session key the overlay is stored under."
  @spec session_key() :: String.t()
  def session_key, do: @session_key

  @doc "The platform permission needed to start an impersonation."
  @spec permission() :: String.t()
  def permission, do: @permission

  @doc "True when impersonation is turned on (the `impersonation.enabled` setting)."
  @spec enabled?() :: boolean()
  def enabled?, do: Dwarpal.Settings.get("impersonation.enabled") == true

  @doc "How long an impersonation lasts, in seconds (`impersonation.ttl_seconds`)."
  @spec ttl_seconds() :: pos_integer()
  def ttl_seconds, do: Dwarpal.Config.get([:impersonation, :ttl_seconds])

  @doc ":ok when impersonation is on, else `{:error, :disabled}`."
  @spec ensure_enabled() :: :ok | {:error, :disabled}
  def ensure_enabled do
    if enabled?(), do: :ok, else: {:error, :disabled}
  end

  @doc """
  Checks that `scope` (a platform operator) may start impersonating `target`.

  Returns `:ok`, or `{:error, reason}`:

    * `:forbidden` - the operator lacks `platform_users:impersonate`.
    * `:self` - the operator and the target are the same user.
    * `:forbidden_target` - the target holds a platform role; an operator may
      not impersonate another operator, so support cannot borrow admin powers.
  """
  @spec ensure_allowed(Scope.t(), User.t()) :: :ok | {:error, atom()}
  def ensure_allowed(%Scope{user: operator} = scope, %User{} = target) do
    cond do
      not Dwarpal.platform_can?(scope, @permission) -> {:error, :forbidden}
      operator && operator.id == target.id -> {:error, :self}
      has_platform_role?(target) -> {:error, :forbidden_target}
      true -> :ok
    end
  end

  defp has_platform_role?(%User{platform_roles: roles}) when is_list(roles), do: roles != []
  defp has_platform_role?(_user), do: false

  @doc """
  The overlay record to store in the session for `operator` viewing `target`.
  It carries the two user ids and the moment it expires.
  """
  @spec overlay(User.t(), User.t()) :: map()
  def overlay(%User{} = operator, %User{} = target) do
    %{
      "user_id" => target.id,
      "impersonator_id" => operator.id,
      "expires_at" => now() + ttl_seconds()
    }
  end

  @doc """
  The active overlay held in a session map, or `nil` when there is none or it
  has expired. `session` is the Phoenix session (string keys), or `nil`.
  """
  @spec active(map() | nil) :: map() | nil
  def active(%{@session_key => %{"expires_at" => expires_at} = overlay})
      when is_integer(expires_at) do
    if expires_at > now(), do: overlay
  end

  def active(_session), do: nil

  @doc """
  Overlays an active impersonation on `base`, the operator's own scope.

  When impersonation is on, the session holds an unexpired overlay, the
  operator still holds the impersonation permission, and the target still exists, this returns a scope
  for the target with `impersonator` set to the operator. Otherwise it returns
  `base` unchanged, so a lapsed, revoked or dangling overlay falls back to the
  operator with no error.
  """
  @spec apply(Scope.t(), map() | nil) :: Scope.t()
  def apply(%Scope{user: %User{} = operator} = base, session) do
    with %{"user_id" => target_id} <- active(session),
         true <- enabled?(),
         true <- Dwarpal.platform_can?(base, @permission),
         %User{} = target <- Accounts.get_user(target_id) do
      %{Scope.for_user(%{target | credential_lock: :impersonation}) | impersonator: operator}
    else
      _ -> base
    end
  end

  def apply(%Scope{} = base, _session), do: base

  @doc false
  # For the functions that change how a person signs in.
  @spec forbid!(User.t()) :: :ok
  def forbid!(%User{credential_lock: nil}), do: :ok
  def forbid!(%User{}), do: raise(Dwarpal.ForbiddenError)

  @doc false
  def refusal(%User{credential_lock: :sso}), do: "is not available in a single sign-on session"
  def refusal(%User{}), do: "is not available while viewing as someone else"

  defp now, do: System.system_time(:second)
end
