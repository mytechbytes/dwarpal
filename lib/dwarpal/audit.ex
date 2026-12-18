defmodule Dwarpal.Audit do
  @moduledoc """
  The audit log of security events (AU-01).

  Dwarpal records these, with who did it and when:

  | Action | When |
  | --- | --- |
  | `user.signed_in` | any successful sign-in |
  | `user.sign_in_failed` | a wrong password, or a locked account |
  | `user.locked` | too many failed passwords |
  | `user.password_changed`, `user.password_reset` | |
  | `user.session_revoked` | the user signed out one of their devices |
  | `user.email_changed` | |
  | `user.impersonation_started`, `user.impersonation_stopped` | a platform operator started or left viewing the app as another user (AD-03) |
  | `user.suspended`, `user.unsuspended`, `user.sign_in_reset` | a platform operator suspended an account, lifted it, or reset its sign-in (AD-02) |
  | `workspace.updated` | settings changed |
  | `member.roles_changed`, `member.removed`, `member.left` | |
  | `invitation.sent`, `invitation.resent`, `invitation.revoked`, `invitation.accepted` | |
  | `app.enabled`, `app.disabled` | |

  Workspace events carry the workspace id and are protected by row-level
  security like any workspace data. Account events have no workspace and are
  only read by Dwarpal's system context. Passwords, tokens and email links are
  never recorded.

  Set `config :dwarpal, audit: [enabled: false]` to turn it off, or
  `audit: [store_ip: false]` to keep sign-in events without the IP address.
  Both are also runtime settings (`Dwarpal.Settings`): `put("audit.enabled", ...)`
  and `put("audit.store_ip", ...)` override the config value without a deploy.

  Add your own events with `log/2`. Read a workspace's events with `list/2`, and
  everything, including account events, with `list_platform/2`. Events are kept
  until you remove them: schedule `prune/1`.
  """

  import Ecto.Query, warn: false

  alias Dwarpal.Audit.Event
  alias Dwarpal.{Query, Scope, Tenant}

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc """
  Records an event.

  Options:

    * `:workspace` - a workspace or its id.
    * `:actor` - the user (or id) who did it.
    * `:ip` - the client address as a string.
    * `:metadata` - a map of small facts, such as `%{"roles" => [...]}`. Keep
      secrets out of it.
  """
  @spec log(String.t(), keyword()) :: :ok
  def log(action, opts \\ []) when is_binary(action) do
    if Dwarpal.Settings.get("audit.enabled") do
      event = %Event{
        action: action,
        workspace_id: id(opts[:workspace]),
        actor_id: id(opts[:actor]),
        ip: if(Dwarpal.Settings.get("audit.store_ip"), do: opts[:ip]),
        metadata: stringify(opts[:metadata] || %{})
      }

      # The system context, so it works from anywhere, even for events that
      # have no workspace.
      Tenant.system(fn -> repo().insert!(event) end)
    end

    :ok
  end

  @doc """
  The newest events of the scope's workspace. Needs the `audit:read`
  permission, which only the owner holds until you give it to a role.

  Options: `:limit` (default 50), `:action` (an exact action name).
  """
  @spec list(Scope.t(), keyword()) :: [Event.t()]
  def list(%Scope{} = scope, opts \\ []) do
    Dwarpal.authorize!(scope, "audit:read")
    limit = Keyword.get(opts, :limit, 50)

    {:ok, events} =
      Tenant.transaction(scope, fn ->
        Event
        |> Query.scoped(scope)
        |> maybe_action(opts[:action])
        |> order_by([e], desc: e.inserted_at, desc: e.id)
        |> limit(^limit)
        |> repo().all()
      end)

    events
  end

  defp maybe_action(query, nil), do: query
  defp maybe_action(query, action), do: where(query, [e], e.action == ^action)

  @doc """
  The newest events of the whole platform: every workspace, and the account
  events that have no workspace. For the people who run the product, and the
  only way to read the log in an app with no workspaces.

  Needs the platform permission `platform_audit:read`, which `platform_admin`
  holds (`Dwarpal.Platform`). A workspace permission is not enough.

  Options: `:limit` (default 50), `:action` (an exact action name), `:actor`
  (a user id).
  """
  @spec list_platform(Scope.t(), keyword()) :: [Event.t()]
  def list_platform(%Scope{} = scope, opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_audit:read")
    limit = Keyword.get(opts, :limit, 50)

    Tenant.system(fn ->
      Event
      |> maybe_action(opts[:action])
      |> maybe_actor(opts[:actor])
      |> order_by([e], desc: e.inserted_at, desc: e.id)
      |> limit(^limit)
      |> repo().all()
    end)
  end

  defp maybe_actor(query, nil), do: query
  defp maybe_actor(query, actor_id), do: where(query, [e], e.actor_id == ^actor_id)

  @doc "Deletes events older than `days`. Returns how many. For a scheduled job."
  @spec prune(pos_integer()) :: non_neg_integer()
  def prune(days) when is_integer(days) and days > 0 do
    cutoff = DateTime.utc_now() |> DateTime.add(-days * 86_400, :second)

    {count, _} =
      Tenant.system(fn ->
        repo().delete_all(from e in Event, where: e.inserted_at < ^cutoff)
      end)

    count
  end

  defp id(nil), do: nil
  defp id(%{id: id}), do: id
  defp id(id) when is_binary(id), do: id

  defp stringify(map), do: map |> Jason.encode!() |> Jason.decode!()
end
