defmodule Dwarpal.Plans do
  @moduledoc """
  Plan limits for a workspace (AP-03): how many seats it has, which apps may be
  on, and host-defined usage quotas. **Dwarpal does not bill.** The host's
  billing writes the limits with `put/2`; Dwarpal reads them and enforces the
  two it owns:

    * **Seats** — the most members a workspace may have. Counted as current
      members plus open (pending, unexpired) invitations, so a burst of invites
      cannot overshoot. Enforced inside `Dwarpal.Invitations`.
    * **Apps** — which apps may be switched on. Enforced inside
      `Dwarpal.Apps.enable/2`.

  **Usage quotas** (e.g. documents) are host-defined: Dwarpal stores the number
  and offers `quota/2`, but the host increments and enforces them.

  A limit of `nil` means unlimited (and, for apps, all apps allowed). A
  workspace with no plan row uses the configured default (`config :dwarpal,
  plans: [...]`), which is unlimited unless set — so a self-hoster without
  billing is unlimited and nothing breaks before billing is wired up.

  Limits change only on billing events, so they are read straight from the row
  on the mutations that need them (invite, enable) rather than cached; those
  mutations are infrequent.

  ## Trials and expiry

  A plan has a status (AP-04). With `plans: [trial: {3, :month}]` a new
  workspace starts on a trial. A trial past its end, a paid period past
  `paid_until`, or a plan expired by hand is *expired*, and `on_expiry` says
  what that means: read-only, or the default limits. Enforce read-only with
  `require_writable/2` and `{Dwarpal.Auth.LiveHooks, :require_writable}`, or ask
  `writable?/1`. `put/2` changes limits only, never the status or dates.

  `plans: [enabled: false]` turns all of this off for an app without plans:
  every workspace reads as active, no trial starts, and the generated screens
  show no plan banner or controls.

  ## Downgrades are soft

  A downgrade can leave a workspace over a new, lower limit. Dwarpal never
  removes members or disables apps to fit: it refuses *new* adds (`:seat_limit`)
  and refuses switching on *more* apps (`:app_not_in_plan`); what is already
  there keeps working.
  """

  import Ecto.Query

  use Gettext, backend: Dwarpal.Gettext

  alias Dwarpal.{Audit, Notifications, Query, Scope, Tenant}
  alias Dwarpal.Invitations.Invitation
  alias Dwarpal.Plans.WorkspacePlan
  alias Dwarpal.Workspaces.{Membership, Workspace}

  defp repo, do: Dwarpal.Config.get(:repo)

  @type status :: %{
          status: :trial | :active | :expired,
          ends_at: DateTime.t() | nil,
          days_left: non_neg_integer() | nil
        }

  @manage "platform_workspaces:manage_plans"

  @doc "True unless `plans: [enabled: false]`."
  @spec enabled?() :: boolean()
  def enabled?, do: Dwarpal.Config.get([:plans, :enabled])
  @day 86_400

  @type limits :: %{
          name: String.t(),
          seats: non_neg_integer() | nil,
          apps: [String.t()] | nil,
          quotas: map()
        }

  ## Writing (billing)

  @doc """
  Sets the workspace's plan limits. The host's billing calls this; it is a
  system write, not a permission-gated user action. It replaces the whole plan,
  so a limit left out becomes unlimited. Options: `:plan` (the name), `:seats`,
  `:apps` (a list of app ids), `:quotas` (a map). Returns `{:ok, limits}`.
  """
  @spec put(Workspace.t() | Ecto.UUID.t(), keyword()) :: {:ok, limits()}
  def put(workspace_or_id, opts \\ []) do
    workspace_id = workspace_id(workspace_or_id)

    attrs = %{
      name: opts[:plan] || opts[:name],
      seats: opts[:seats],
      apps: opts[:apps],
      quotas: opts[:quotas] || %{}
    }

    Tenant.system(fn ->
      %WorkspacePlan{workspace_id: workspace_id}
      |> WorkspacePlan.changeset(attrs)
      |> repo().insert!(
        on_conflict: {:replace, [:name, :seats, :apps, :quotas, :updated_at]},
        conflict_target: [:workspace_id]
      )
    end)

    {:ok, get(workspace_id)}
  end

  @doc "Removes the workspace's plan row, reverting it to the configured default."
  @spec clear(Workspace.t() | Ecto.UUID.t()) :: :ok
  def clear(workspace_or_id) do
    workspace_id = workspace_id(workspace_or_id)

    Tenant.system(fn ->
      repo().delete_all(from p in WorkspacePlan, where: p.workspace_id == ^workspace_id)
    end)

    :ok
  end

  ## Status (AP-04 to AP-08)

  @doc """
  Where the workspace's plan stands. A workspace with no plan row is active with
  no end (AP-11).
  """
  @spec status(Scope.t() | Workspace.t() | Ecto.UUID.t()) :: status()
  def status(%Scope{} = scope), do: status(Query.workspace_id!(scope))

  def status(workspace_or_id) do
    workspace_id = workspace_id(workspace_or_id)

    if enabled?(),
      do: Tenant.system(fn -> workspace_id |> row() |> status_of() end),
      else: status_of(nil)
  end

  @doc "False when the plan has expired and `on_expiry` is `:read_only` (AP-07)."
  @spec writable?(Scope.t() | Workspace.t() | Ecto.UUID.t()) :: boolean()
  def writable?(target),
    do:
      Dwarpal.Config.get([:plans, :on_expiry]) != :read_only or status(target).status != :expired

  @doc """
  A plug: `plug :require_writable`. In a read-only workspace, anything but
  `GET`, `HEAD` and `OPTIONS` answers 403. Leave it off the routes that export
  and delete the workspace.
  """
  @spec require_writable(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def require_writable(%Plug.Conn{method: method} = conn, _opts)
      when method in ~w(GET HEAD OPTIONS),
      do: conn

  def require_writable(conn, _opts) do
    case conn.assigns[:current_scope] do
      %Scope{workspace: %Workspace{}} = scope ->
        if writable?(scope),
          do: conn,
          else:
            conn |> Plug.Conn.send_resp(403, "This workspace is read-only.") |> Plug.Conn.halt()

      _ ->
        conn
    end
  end

  @doc """
  Marks the plan paid, until `:paid_until` (a `DateTime`) or with no end. For
  the host's billing; operators use `Dwarpal.Admin.change_plan/3`.
  """
  @spec activate(Workspace.t() | Ecto.UUID.t(), keyword()) :: :ok
  def activate(workspace_or_id, opts \\ []) do
    write_status(workspace_or_id, %{
      status: "active",
      trial_ends_at: nil,
      paid_until: seconds(opts[:paid_until])
    })
  end

  @doc "Puts the workspace on a trial that ends at `ends_at`."
  @spec start_trial(Workspace.t() | Ecto.UUID.t(), DateTime.t()) :: :ok
  def start_trial(workspace_or_id, %DateTime{} = ends_at) do
    write_status(workspace_or_id, %{
      status: "trial",
      trial_ends_at: seconds(ends_at),
      paid_until: nil
    })
  end

  @doc "Ends the plan now."
  @spec expire(Workspace.t() | Ecto.UUID.t()) :: :ok
  def expire(workspace_or_id), do: write_status(workspace_or_id, %{status: "expired"})

  @doc false
  # The operator's actions (AP-08), checked and audited.
  def operator_change(%Scope{} = scope, workspace_id, change) do
    cond do
      not Dwarpal.platform_can?(scope, @manage) ->
        {:error, :forbidden}

      not enabled?() ->
        {:error, :disabled}

      too_many_days?(change) ->
        {:error, :too_many_days}

      true ->
        apply_change(workspace_id, change)

        Audit.log("plan.changed",
          actor: scope.user,
          workspace: workspace_id,
          metadata: change_metadata(change, status(workspace_id))
        )

        :ok
    end
  end

  defp too_many_days?({:extend_trial, days}) when is_integer(days),
    do: days > Dwarpal.Config.get([:plans, :max_extension_days])

  defp too_many_days?(_change), do: false

  defp apply_change(id, {:extend_trial, days}) when is_integer(days) and days > 0 do
    now = DateTime.utc_now()
    current = status(id)

    from =
      if current.ends_at && DateTime.compare(current.ends_at, now) == :gt,
        do: current.ends_at,
        else: now

    start_trial(id, DateTime.add(from, days * @day, :second))
  end

  defp apply_change(id, :activate), do: activate(id)
  defp apply_change(id, {:activate, %DateTime{} = until}), do: activate(id, paid_until: until)
  defp apply_change(id, :expire), do: expire(id)

  defp change_name({name, _}), do: to_string(name)
  defp change_name(name), do: to_string(name)

  defp change_metadata(change, %{status: status, ends_at: ends_at}) do
    %{
      "change" => change_name(change),
      "status" => to_string(status),
      "ends_at" => ends_at && DateTime.to_iso8601(ends_at)
    }
  end

  defp write_status(workspace_or_id, attrs) do
    workspace_id = workspace_id(workspace_or_id)

    Tenant.system(fn ->
      %WorkspacePlan{workspace_id: workspace_id}
      |> Ecto.Changeset.change(attrs)
      |> repo().insert!(
        on_conflict: {:replace, Map.keys(attrs) ++ [:updated_at]},
        conflict_target: [:workspace_id]
      )
    end)

    :ok
  end

  @doc false
  # The row a new workspace starts with, when a trial is configured (AP-05).
  def trial_row(workspace_id) do
    case enabled?() && Dwarpal.Config.get([:plans, :trial]) do
      trial when trial in [nil, false] ->
        nil

      trial ->
        %WorkspacePlan{
          workspace_id: workspace_id,
          status: "trial",
          trial_ends_at: seconds(add(DateTime.utc_now(), trial))
        }
    end
  end

  @doc false
  # Tells owners their plan is about to end, once per reminder day (AP-10).
  # Returns how many workspaces were told.
  def send_expiry_notices do
    case (enabled?() && Dwarpal.Config.get([:plans, :notice_days])) || [] do
      [] ->
        0

      days ->
        horizon = DateTime.utc_now() |> DateTime.add((Enum.max(days) + 1) * @day, :second)

        rows =
          Tenant.system(fn ->
            repo().all(
              from p in WorkspacePlan,
                join: w in assoc(p, :workspace),
                where: is_nil(w.deleted_at) and p.status != "expired",
                where: p.trial_ends_at <= ^horizon or p.paid_until <= ^horizon,
                preload: [workspace: w]
            )
          end)

        Enum.count(rows, &notify_expiry(&1, days))
    end
  end

  defp notify_expiry(plan, thresholds) do
    ends_at = ends_at(plan)
    left = ends_at && days_until(ends_at)
    due = left && thresholds |> Enum.filter(&(&1 >= left)) |> Enum.min(fn -> nil end)

    cond do
      is_nil(due) -> false
      plan.notice_for == ends_at and plan.notice_days <= due -> false
      # A plan that ended long ago is not news.
      DateTime.diff(DateTime.utc_now(), ends_at) > 2 * @day -> false
      true -> send_notice(plan, ends_at, left, due)
    end
  end

  defp send_notice(plan, ends_at, left, due) do
    Tenant.system(fn ->
      repo().transaction(fn ->
        plan |> Ecto.Changeset.change(notice_days: due, notice_for: ends_at) |> repo().update!()

        Notifications.notify(owners(plan.workspace_id), :plan_expiry, fn _owner ->
          %{
            workspace: plan.workspace,
            title: expiry_title(plan.workspace.name, left),
            body:
              dgettext("emails", "The plan ends on %{date}.",
                date: Calendar.strftime(ends_at, "%d %b %Y")
              ),
            path: Dwarpal.Workspaces.path(plan.workspace)
          }
        end)
      end)
    end)

    true
  end

  defp expiry_title(name, 0),
    do: dgettext("emails", "The plan of %{workspace} has ended", workspace: name)

  defp expiry_title(name, days) do
    dngettext(
      "emails",
      "The plan of %{workspace} ends in %{count} day",
      "The plan of %{workspace} ends in %{count} days",
      days,
      workspace: name
    )
  end

  defp owners(workspace_id) do
    repo().all(
      from m in Membership,
        join: u in assoc(m, :user),
        where: m.workspace_id == ^workspace_id and "owner" in m.roles,
        select: u
    )
  end

  defp row(workspace_id),
    do: repo().one(from p in WorkspacePlan, where: p.workspace_id == ^workspace_id)

  defp ends_at(%{status: "trial", trial_ends_at: at}), do: at
  defp ends_at(%{paid_until: at}), do: at

  defp status_of(nil), do: %{status: :active, ends_at: nil, days_left: nil}

  defp status_of(plan) do
    ends_at = ends_at(plan)

    status =
      cond do
        plan.status == "expired" -> :expired
        ends_at && DateTime.compare(ends_at, DateTime.utc_now()) != :gt -> :expired
        plan.status == "trial" -> :trial
        true -> :active
      end

    %{status: status, ends_at: ends_at, days_left: ends_at && days_until(ends_at)}
  end

  defp days_until(at), do: max(0, ceil(DateTime.diff(at, DateTime.utc_now()) / @day))

  defp seconds(nil), do: nil
  defp seconds(at), do: DateTime.truncate(at, :second)

  defp add(from, {count, :day}), do: DateTime.add(from, count * @day, :second)

  # Calendar months: a date past the end of the target month lands on its last day.
  defp add(from, {count, :month}) do
    date = DateTime.to_date(from)
    months = date.year * 12 + date.month - 1 + count
    {year, month} = {div(months, 12), rem(months, 12) + 1}
    day = min(date.day, :calendar.last_day_of_the_month(year, month))

    DateTime.new!(Date.new!(year, month, day), DateTime.to_time(from))
  end

  ## Reading

  @doc """
  The workspace's effective limits: its plan row, or the configured default when
  it has none. Reads in the system context, so it works with or without a scope.
  """
  @spec get(Scope.t() | Workspace.t() | Ecto.UUID.t()) :: limits()
  def get(%Scope{} = scope), do: get(Query.workspace_id!(scope))

  def get(workspace_or_id) do
    workspace_id = workspace_id(workspace_or_id)
    Tenant.system(fn -> load(workspace_id) end)
  end

  @doc """
  The usage quota named `key` (an atom or string), or `nil` when unlimited. The
  host reads this to enforce its own counters.
  """
  @spec quota(Scope.t() | Workspace.t() | Ecto.UUID.t(), atom() | String.t()) ::
          integer() | nil
  def quota(target, key), do: Map.get(get(target).quotas, to_string(key))

  @doc """
  The workspace's seat usage as `{used, limit}`, where `used` counts members
  plus open invitations and `limit` is `nil` when unlimited. For display.
  """
  @spec seat_usage(Scope.t() | Workspace.t() | Ecto.UUID.t()) ::
          {non_neg_integer(), non_neg_integer() | nil}
  def seat_usage(%Scope{} = scope) do
    workspace_id = Query.workspace_id!(scope)
    {:ok, usage} = Tenant.transaction(scope, fn -> count_seats(workspace_id, "") end)
    {usage, get(workspace_id).seats}
  end

  def seat_usage(workspace_or_id) do
    workspace_id = workspace_id(workspace_or_id)
    used = Tenant.system(fn -> count_seats(workspace_id, "") end)
    {used, load_via_system(workspace_id).seats}
  end

  ## Enforcement (called inside the mutation's own transaction)

  @doc false
  # :ok unless adding one more seat would exceed the limit. `email` is the
  # invitee, excluded from the open-invitation count so re-inviting them does
  # not count their existing invitation twice. Runs inside the caller's tenant
  # transaction, where RLS scopes the counts to the workspace.
  @spec check_seat(Ecto.UUID.t(), String.t()) :: :ok | {:error, :seat_limit}
  def check_seat(workspace_id, email) do
    case load(workspace_id).seats do
      nil -> :ok
      seats -> if count_seats(workspace_id, email) < seats, do: :ok, else: {:error, :seat_limit}
    end
  end

  @doc false
  # True when `app_id` may be switched on. Runs inside the caller's transaction.
  @spec app_allowed?(Ecto.UUID.t(), String.t()) :: boolean()
  def app_allowed?(workspace_id, app_id) do
    case load(workspace_id).apps do
      nil -> true
      allowed -> app_id in allowed
    end
  end

  ## Internals

  defp count_seats(workspace_id, exempt_email) do
    members =
      repo().aggregate(from(m in Membership, where: m.workspace_id == ^workspace_id), :count)

    now = DateTime.utc_now()

    invites =
      repo().aggregate(
        from(i in Invitation,
          where:
            i.workspace_id == ^workspace_id and is_nil(i.accepted_at) and is_nil(i.revoked_at) and
              i.expires_at > ^now and i.email != ^exempt_email
        ),
        :count
      )

    members + invites
  end

  defp load_via_system(workspace_id), do: Tenant.system(fn -> load(workspace_id) end)

  defp load(workspace_id) do
    plan = row(workspace_id)
    defaults = defaults()

    # An expired plan falls back to the default limits when config says so.
    plan =
      if Dwarpal.Config.get([:plans, :on_expiry]) == :default_plan and
           status_of(plan).status == :expired,
         do: nil,
         else: plan

    %{
      name: (plan && plan.name) || defaults.name,
      seats: if(plan, do: plan.seats, else: defaults.seats),
      apps: if(plan, do: plan.apps, else: defaults.apps),
      quotas: (plan && plan.quotas) || %{}
    }
  end

  defp defaults do
    %{
      name: Dwarpal.Config.get([:plans, :default_name]) || "free",
      seats: Dwarpal.Config.get([:plans, :default_seats]),
      apps: Dwarpal.Config.get([:plans, :default_apps])
    }
  end

  defp workspace_id(%Workspace{id: id}), do: id
  defp workspace_id(id) when is_binary(id), do: id
end
