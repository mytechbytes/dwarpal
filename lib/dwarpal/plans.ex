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

  ## Downgrades are soft

  A downgrade can leave a workspace over a new, lower limit. Dwarpal never
  removes members or disables apps to fit: it refuses *new* adds (`:seat_limit`)
  and refuses switching on *more* apps (`:app_not_in_plan`); what is already
  there keeps working.
  """

  import Ecto.Query

  alias Dwarpal.{Query, Scope, Tenant}
  alias Dwarpal.Invitations.Invitation
  alias Dwarpal.Plans.WorkspacePlan
  alias Dwarpal.Workspaces.{Membership, Workspace}

  defp repo, do: Dwarpal.Config.get(:repo)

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
    plan = repo().one(from p in WorkspacePlan, where: p.workspace_id == ^workspace_id)
    defaults = defaults()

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
