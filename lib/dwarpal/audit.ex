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
  | `workspace.sso_configured`, `workspace.sso_removed` | a workspace's SSO connection was set up or removed (ID-14) |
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

  # The most events a single CSV export returns, so one request cannot try to
  # load an unbounded log into memory.
  @export_cap 10_000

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
  The newest events of the scope's workspace, with the actor preloaded. Needs
  the `audit:read` permission, which only the owner holds until you give it to
  a role.

  Options (all optional): `:limit` (default 50), `:offset` (events to skip,
  default 0, for paging), `:action` (an exact action name), `:actor` (a user
  id), `:since` and `:until` (`DateTime`s, inclusive).
  """
  @spec list(Scope.t(), keyword()) :: [Event.t()]
  def list(%Scope{} = scope, opts \\ []) do
    Dwarpal.authorize!(scope, "audit:read")
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)

    {:ok, events} =
      Tenant.transaction(scope, fn ->
        Event
        |> Query.scoped(scope)
        |> filter(opts)
        |> order_by(^Query.order(opts[:sort], ~w(action inserted_at)))
        |> limit(^limit)
        |> offset(^offset)
        |> preload(:actor)
        |> repo().all()
      end)

    events
  end

  @doc """
  How many events of the scope's workspace match the options of `list/2`
  (`:action`, `:actor`, `:since`, `:until`; paging options are ignored). Needs
  the `audit:read` permission. Use it with `:limit` and `:offset` to page.
  """
  @spec count(Scope.t(), keyword()) :: non_neg_integer()
  def count(%Scope{} = scope, opts \\ []) do
    Dwarpal.authorize!(scope, "audit:read")

    {:ok, total} =
      Tenant.transaction(scope, fn ->
        Event
        |> Query.scoped(scope)
        |> filter(opts)
        |> repo().aggregate(:count)
      end)

    total
  end

  @doc """
  A CSV (RFC 4180) of the workspace's audit events matching the same options as
  `list/2`, newest first. The `:limit` option defaults to #{@export_cap} here (a
  safety cap) rather than 50. Columns: time, action, actor, IP, metadata. Needs
  the `audit:read` and `audit:export` permissions.
  """
  @spec export_csv(Scope.t(), keyword()) :: binary()
  def export_csv(%Scope{} = scope, opts \\ []) do
    Dwarpal.authorize!(scope, "audit:export")

    scope
    |> list(Keyword.put_new(opts, :limit, @export_cap))
    |> to_csv()
  end

  defp filter(query, opts) do
    query
    |> maybe_action(opts[:action])
    |> maybe_actor(opts[:actor])
    |> maybe_since(opts[:since])
    |> maybe_until(opts[:until])
  end

  defp maybe_action(query, action) when action in [nil, ""], do: query
  defp maybe_action(query, action), do: where(query, [e], e.action == ^action)

  defp maybe_since(query, nil), do: query
  defp maybe_since(query, %DateTime{} = since), do: where(query, [e], e.inserted_at >= ^since)

  defp maybe_until(query, nil), do: query
  defp maybe_until(query, %DateTime{} = until), do: where(query, [e], e.inserted_at <= ^until)

  @doc """
  The newest events of the whole platform: every workspace, and the account
  events that have no workspace. For the people who run the product, and the
  only way to read the log in an app with no workspaces.

  Needs the platform permission `platform_audit:read`, which `platform_admin`
  holds (`Dwarpal.Platform`). A workspace permission is not enough.

  Options: `:limit` (default 50), `:offset` (default 0), `:action` (an exact
  action name), `:actor` (a user id).
  """
  @spec list_platform(Scope.t(), keyword()) :: [Event.t()]
  def list_platform(%Scope{} = scope, opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_audit:read")
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)

    Tenant.system(fn ->
      Event
      |> filter(opts)
      |> order_by(^Query.order(opts[:sort], ~w(action inserted_at)))
      |> limit(^limit)
      |> offset(^offset)
      |> repo().all()
    end)
  end

  @doc """
  How many events of the whole platform match the options of `list_platform/2`.
  Needs `platform_audit:read`.
  """
  @spec count_platform(Scope.t(), keyword()) :: non_neg_integer()
  def count_platform(%Scope{} = scope, opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_audit:read")
    Tenant.system(fn -> Event |> filter(opts) |> repo().aggregate(:count) end)
  end

  defp maybe_actor(query, actor) when actor in [nil, ""], do: query
  defp maybe_actor(query, actor_id), do: where(query, [e], e.actor_id == ^actor_id)

  defp to_csv(events) do
    header = ["Time", "Action", "Actor", "IP", "Metadata"]

    rows =
      Enum.map(events, fn event ->
        [
          DateTime.to_iso8601(event.inserted_at),
          event.action,
          actor_label(event),
          event.ip || "",
          encode_metadata(event.metadata)
        ]
      end)

    [header | rows]
    |> Enum.map_join("\r\n", &csv_row/1)
    |> Kernel.<>("\r\n")
  end

  defp actor_label(%Event{actor: %Dwarpal.Accounts.User{email: email}}), do: email
  defp actor_label(%Event{actor_id: nil}), do: ""
  defp actor_label(%Event{actor_id: id}), do: id

  defp encode_metadata(map) when map == %{} or is_nil(map), do: ""
  defp encode_metadata(map), do: Jason.encode!(map)

  # A spreadsheet runs a cell that starts like a formula; the quote makes it text.
  defp defuse(<<first, _::binary>> = text) when first in [?=, ?+, ?-, ?@, ?\t, ?\r],
    do: "'" <> text

  defp defuse(text), do: text

  defp csv_row(fields), do: Enum.map_join(fields, ",", &csv_field/1)

  defp csv_field(value) do
    string = value |> to_string() |> defuse()

    if String.contains?(string, [",", "\"", "\n", "\r"]) do
      ~s("#{String.replace(string, "\"", "\"\"")}")
    else
      string
    end
  end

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
