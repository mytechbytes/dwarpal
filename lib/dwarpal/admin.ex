defmodule Dwarpal.Admin do
  @moduledoc """
  The platform admin console's backend (AD-02): searching users and workspaces,
  suspending them, and resetting a user's sign-in.

  These are platform operations — the people who run the product, not members of
  any workspace — so they read and write through `Dwarpal.Tenant.system/1` and
  are gated by platform permissions (RP-06), not workspace ones:

    * reading (`search_users/3`, `search_workspaces/3`, `get_user/2`) needs
      `platform_users:read` or `platform_workspaces:read`, which the default
      `support` role holds;
    * acting on a user (`suspend_user/2`, `unsuspend_user/2`, `reset_sign_in/2`)
      needs `platform_users:manage`, which only `platform_admin` holds.

  It also backs the other admin screens: creating a workspace and adding an
  owner (`platform_workspaces:manage`), runtime settings and test email
  (`platform_settings:manage`) and platform roles (`platform_roles:manage`).

  Suspending or unsuspending a workspace is `Dwarpal.Workspaces.suspend_workspace/2`
  and `unsuspend_workspace/2` (needs `platform_workspaces:suspend`).

  A read raises `Dwarpal.ForbiddenError` without the permission; an action
  returns `{:error, :forbidden}`.
  """

  import Ecto.Query

  alias Dwarpal.{Accounts, ApiTokens, Audit, Events, Permissions, Scope, Tenant}
  alias Dwarpal.Accounts.{User, UserNotifier}
  alias Dwarpal.Email.Templates
  alias Dwarpal.Workspaces.{Membership, Workspace}

  defp repo, do: Dwarpal.Config.get(:repo)

  @default_limit 25

  @doc """
  Users whose email or name contains `query` (case-insensitive), newest first.
  An empty query lists the newest users. Needs `platform_users:read`.

  Options: `:limit` (default #{@default_limit}), `:offset` (default 0, for paging)
  and `:status`, a list of `"suspended"` and/or `"locked"`: only users in any
  of those states.
  """
  @spec search_users(Scope.t(), String.t(), keyword()) :: [User.t()]
  def search_users(%Scope{} = scope, query \\ "", opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_users:read")
    limit = Keyword.get(opts, :limit, @default_limit)
    offset = Keyword.get(opts, :offset, 0)

    Tenant.system(fn ->
      query
      |> users_query(opts)
      |> order_by(^Dwarpal.Query.order(opts[:sort], ~w(email name inserted_at)))
      |> limit(^limit)
      |> offset(^offset)
      |> repo().all()
    end)
  end

  @doc """
  How many users match `search_users/3` with the same `query` and `:status`
  (paging options are ignored). Needs `platform_users:read`.
  """
  @spec count_users(Scope.t(), String.t(), keyword()) :: non_neg_integer()
  def count_users(%Scope{} = scope, query \\ "", opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_users:read")
    Tenant.system(fn -> query |> users_query(opts) |> repo().aggregate(:count) end)
  end

  defp users_query(query, opts) do
    User
    |> search_where(query, [:email, :name])
    |> user_status(List.wrap(opts[:status]))
  end

  defp user_status(queryable, []), do: queryable

  defp user_status(queryable, statuses) do
    now = DateTime.utc_now()

    condition =
      Enum.reduce(statuses, dynamic(false), fn
        "suspended", acc -> dynamic([u], ^acc or not is_nil(u.suspended_at))
        "locked", acc -> dynamic([u], ^acc or u.locked_until > ^now)
        _other, acc -> acc
      end)

    where(queryable, ^condition)
  end

  @doc """
  Workspaces whose name or slug contains `query`, newest first (soft-deleted
  ones included). An empty query lists the newest. Needs `platform_workspaces:read`.

  Options: `:limit` (default #{@default_limit}), `:offset` (default 0, for paging)
  and `:status`, a list of `"suspended"` and/or `"deleted"`: only workspaces in
  any of those states.
  """
  @spec search_workspaces(Scope.t(), String.t(), keyword()) :: [Workspace.t()]
  def search_workspaces(%Scope{} = scope, query \\ "", opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_workspaces:read")
    limit = Keyword.get(opts, :limit, @default_limit)
    offset = Keyword.get(opts, :offset, 0)

    Tenant.system(fn ->
      query
      |> workspaces_query(opts)
      |> order_by(^Dwarpal.Query.order(opts[:sort], ~w(name slug status inserted_at)))
      |> limit(^limit)
      |> offset(^offset)
      |> repo().all()
    end)
  end

  @doc """
  How many workspaces match `search_workspaces/3` with the same `query` and
  `:status` (paging options are ignored). Needs `platform_workspaces:read`.
  """
  @spec count_workspaces(Scope.t(), String.t(), keyword()) :: non_neg_integer()
  def count_workspaces(%Scope{} = scope, query \\ "", opts \\ []) do
    Dwarpal.platform_authorize!(scope, "platform_workspaces:read")
    Tenant.system(fn -> query |> workspaces_query(opts) |> repo().aggregate(:count) end)
  end

  defp workspaces_query(query, opts) do
    Workspace
    |> search_where(query, [:name, :slug])
    |> workspace_status(List.wrap(opts[:status]))
  end

  defp workspace_status(queryable, []), do: queryable

  defp workspace_status(queryable, statuses) do
    condition =
      Enum.reduce(statuses, dynamic(false), fn
        "suspended", acc -> dynamic([w], ^acc or w.status == "suspended")
        "deleted", acc -> dynamic([w], ^acc or not is_nil(w.deleted_at))
        _other, acc -> acc
      end)

    where(queryable, ^condition)
  end

  @doc "One user by id, or `nil`. Needs `platform_users:read`."
  @spec get_user(Scope.t(), Ecto.UUID.t()) :: User.t() | nil
  def get_user(%Scope{} = scope, id) do
    Dwarpal.platform_authorize!(scope, "platform_users:read")

    case Ecto.UUID.cast(id) do
      {:ok, id} -> Tenant.system(fn -> repo().get(User, id) end)
      :error -> nil
    end
  end

  @doc """
  Suspends a user (AD-02): blocks sign-in and ends their sessions. Needs
  `platform_users:manage`. Returns `{:ok, user}`, `{:error, :forbidden}` or
  `{:error, :not_found}`.
  Suspending your own account is `{:error, :forbidden}`.
  """
  @spec suspend_user(Scope.t(), Ecto.UUID.t()) ::
          {:ok, User.t()} | {:error, :forbidden | :not_found}
  def suspend_user(%Scope{} = scope, id) do
    with_user(scope, id, fn
      # An operator who locked themselves out could not lift it again.
      %User{id: own} when own == scope.user.id ->
        {:error, :forbidden}

      user ->
        transact(fn ->
          updated = update_user(user, suspended_at: now())
          tokens = Accounts.delete_all_user_session_tokens(updated)
          ApiTokens.revoke_all_for_user(updated)
          audit(scope, "user.suspended", user)
          {updated, tokens}
        end)
        |> disconnect()
    end)
  end

  @doc "Lifts a user's suspension (AD-02). Needs `platform_users:manage`."
  @spec unsuspend_user(Scope.t(), Ecto.UUID.t()) ::
          {:ok, User.t()} | {:error, :forbidden | :not_found}
  def unsuspend_user(%Scope{} = scope, id) do
    with_user(scope, id, fn user ->
      updated = update_user(user, suspended_at: nil)
      audit(scope, "user.unsuspended", user)
      {:ok, updated}
    end)
  end

  @doc """
  Changes a workspace's plan (AP-08): `{:extend_trial, days}`, `:activate`,
  `{:activate, paid_until}` or `:expire`. Needs
  `platform_workspaces:manage_plans`; audited as `plan.changed`.
  """
  @spec change_plan(Scope.t(), Ecto.UUID.t(), term()) ::
          :ok | {:error, :forbidden | :not_found | :disabled | :too_many_days}
  def change_plan(%Scope{} = scope, workspace_id, change) do
    with {:ok, id} <- Ecto.UUID.cast(workspace_id),
         %Workspace{} <- Tenant.system(fn -> repo().get(Workspace, id) end) do
      Dwarpal.Plans.operator_change(scope, id, change)
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Resets a user's sign-in (AD-02): ends every session, revokes their
  API tokens and clears any failed-attempt lockout, so they can sign in fresh. Needs `platform_users:manage`.
  """
  @spec reset_sign_in(Scope.t(), Ecto.UUID.t()) ::
          {:ok, User.t()} | {:error, :forbidden | :not_found}
  def reset_sign_in(%Scope{} = scope, id) do
    with_user(scope, id, fn user ->
      transact(fn ->
        updated = update_user(user, failed_attempts: 0, locked_until: nil)
        tokens = Accounts.delete_all_user_session_tokens(updated)
        ApiTokens.revoke_all_for_user(updated, personal: true, actor: scope.user)
        audit(scope, "user.sign_in_reset", user)
        {updated, tokens}
      end)
      |> disconnect()
    end)
  end

  @doc "True unless the admin screens are switched off (`admin: [path: false]`)."
  @spec routes?() :: boolean()
  def routes?, do: Dwarpal.Config.get([:admin, :path]) != false

  @doc "The address of an admin page: `path(\"/users\")`."
  @spec path(String.t()) :: String.t()
  def path(rest \\ "") do
    base = Dwarpal.Config.get([:admin, :path]) || "/admin"

    case String.trim_trailing(base, "/") <> rest do
      "" -> "/"
      path -> path
    end
  end

  @doc """
  Counts for the overview: `:users`, `:suspended_users`, `:new_users` (in seven
  days) and the same for workspaces. Needs `platform_users:read`; the workspace
  counts are `nil` without `platform_workspaces:read`.
  """
  @spec stats(Scope.t()) :: map()
  def stats(%Scope{} = scope) do
    Dwarpal.platform_authorize!(scope, "platform_users:read")
    since = DateTime.add(DateTime.utc_now(), -7 * 86_400, :second)
    workspaces? = Dwarpal.platform_can?(scope, "platform_workspaces:read")

    Tenant.system(fn ->
      count = fn query -> repo().aggregate(query, :count) end
      new = fn schema -> count.(where(schema, [r], r.inserted_at > ^since)) end

      workspace = fn fun -> if workspaces?, do: fun.() end

      %{
        users: count.(User),
        suspended_users: count.(where(User, [u], not is_nil(u.suspended_at))),
        new_users: new.(User),
        workspaces: workspace.(fn -> count.(Workspace) end),
        suspended_workspaces: workspace.(fn -> count.(where(Workspace, status: "suspended")) end),
        new_workspaces: workspace.(fn -> new.(Workspace) end)
      }
    end)
  end

  @doc "One workspace by id, or `nil`. Needs `platform_workspaces:read`."
  @spec get_workspace(Scope.t(), String.t()) :: Workspace.t() | nil
  def get_workspace(%Scope{} = scope, id) do
    Dwarpal.platform_authorize!(scope, "platform_workspaces:read")

    case Ecto.UUID.cast(id) do
      {:ok, id} -> Tenant.system(fn -> repo().get(Workspace, id) end)
      :error -> nil
    end
  end

  @doc "The memberships of a workspace, with users. Needs `platform_workspaces:read`."
  @spec list_workspace_members(Scope.t(), Workspace.t()) :: [Membership.t()]
  def list_workspace_members(%Scope{} = scope, %Workspace{id: id}) do
    Dwarpal.platform_authorize!(scope, "platform_workspaces:read")

    Tenant.system(fn ->
      Membership
      |> where([m], m.workspace_id == ^id)
      |> order_by([m], asc: m.inserted_at, asc: m.id)
      |> preload(:user)
      |> repo().all()
    end)
  end

  @doc """
  Creates a workspace owned by the confirmed account with `owner_email`. Needs
  `platform_workspaces:manage`.
  """
  @spec create_workspace(Scope.t(), String.t(), map()) ::
          {:ok, Workspace.t()}
          | {:error, :forbidden | :user_not_found | :unconfirmed | Ecto.Changeset.t()}
  def create_workspace(%Scope{} = scope, owner_email, attrs) do
    with :ok <- ensure(scope, "platform_workspaces:manage"),
         {:ok, owner} <- confirmed(owner_email),
         {:ok, workspace} <- Dwarpal.Workspaces.create_workspace(owner, attrs) do
      Audit.log("workspace.created_by_operator",
        actor: scope.user,
        workspace: workspace.id,
        metadata: %{"owner_id" => owner.id}
      )

      {:ok, workspace}
    end
  end

  @doc """
  Makes the confirmed account with `email` an owner of the workspace, adding
  them if they are not a member. Needs `platform_workspaces:manage`.
  """
  @spec add_owner(Scope.t(), String.t(), String.t()) ::
          :ok
          | {:error, :forbidden | :not_found | :user_not_found | :unconfirmed | :cannot_sign_in}
  def add_owner(%Scope{} = scope, workspace_id, email) do
    with :ok <- ensure(scope, "platform_workspaces:manage"),
         {:ok, id} <- Ecto.UUID.cast(workspace_id),
         %Workspace{} <- Tenant.system(fn -> repo().get(Workspace, id) end),
         {:ok, user} <- confirmed(email) do
      Tenant.system(fn ->
        case repo().get_by(Membership, workspace_id: id, user_id: user.id) do
          %Membership{login_disabled_at: %DateTime{}} ->
            {:error, :cannot_sign_in}

          nil ->
            repo().insert!(%Membership{workspace_id: id, user_id: user.id, roles: ["owner"]})

          member ->
            member
            |> Ecto.Changeset.change(roles: Enum.uniq(member.roles ++ ["owner"]))
            |> repo().update!()
        end
      end)
      |> case do
        {:error, reason} -> {:error, reason}
        _member -> announce_owner(scope, id, user)
      end
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_found}
    end
  end

  defp announce_owner(scope, workspace_id, user) do
    Events.membership_changed(workspace_id, user.id, :roles)

    Audit.log("workspace.owner_added",
      actor: scope.user,
      workspace: workspace_id,
      metadata: %{"target_id" => user.id}
    )

    :ok
  end

  @doc """
  Sets a runtime setting (`Dwarpal.Settings`), or with `nil` returns it to the
  config default. Needs `platform_settings:manage`; audited as
  `setting.changed`.
  """
  @spec put_setting(Scope.t(), String.t(), term()) :: {:ok, term()} | {:error, term()}
  def put_setting(%Scope{} = scope, key, value) do
    with :ok <- ensure(scope, "platform_settings:manage"),
         true <- Dwarpal.Settings.known?(key) || {:error, {:unknown_key, key}},
         {:ok, value} <- write_setting(key, value) do
      Audit.log("setting.changed",
        actor: scope.user,
        metadata: %{"key" => key, "value" => value}
      )

      {:ok, value}
    end
  end

  defp write_setting(key, nil), do: Dwarpal.Settings.delete(key)
  defp write_setting(key, value), do: Dwarpal.Settings.put(key, value)

  @doc """
  Sends one kind of email, with made-up details, to the person asking. Needs
  `platform_settings:manage`; counted against `rate_limits: [test_email:]`.
  """
  @spec send_test_email(Scope.t(), atom()) :: :ok | {:error, term()}
  def send_test_email(%Scope{user: %User{} = user} = scope, kind) do
    with :ok <- ensure(scope, "platform_settings:manage"),
         true <- kind in Templates.kinds() || {:error, :unknown_kind},
         true <- Dwarpal.Config.get(:mailer) != nil || {:error, :no_mailer},
         :ok <- Dwarpal.RateLimit.check(:test_email, user: user.id),
         assigns = Map.drop(Templates.sample(), [:email, :name]),
         {:ok, _} <- UserNotifier.deliver_test(user.email, kind, user, assigns) do
      :ok
    end
  end

  @doc "The accounts that hold a platform role. Needs `platform_users:read`."
  @spec list_staff(Scope.t()) :: [User.t()]
  def list_staff(%Scope{} = scope) do
    Dwarpal.platform_authorize!(scope, "platform_users:read")

    repo().all(
      from u in User,
        where: fragment("cardinality(?) > 0", u.platform_roles),
        order_by: u.email
    )
  end

  @doc """
  Gives the confirmed account with `email` a platform role. Needs
  `platform_roles:manage`, and every permission the role holds.
  """
  @spec grant_role(Scope.t(), String.t(), String.t()) ::
          {:ok, User.t()}
          | {:error, :forbidden | :user_not_found | :unconfirmed | :unknown_role}
  def grant_role(%Scope{} = scope, email, role) do
    with :ok <- ensure(scope, "platform_roles:manage"),
         :ok <- within_reach(scope, role),
         {:ok, user} <- confirmed(email) do
      Dwarpal.Platform.grant(user, role, actor: scope.user)
    end
  end

  @doc """
  Takes a platform role away. Needs `platform_roles:manage` and every permission
  the role holds. No one can take their own, so there is always an
  administrator left.
  """
  @spec revoke_role(Scope.t(), String.t(), String.t()) ::
          {:ok, User.t()} | {:error, :forbidden | :not_found | :own_role | :unknown_role}
  def revoke_role(%Scope{user: me} = scope, user_id, role) do
    with :ok <- ensure(scope, "platform_roles:manage"),
         :ok <- within_reach(scope, role),
         {:ok, id} <- Ecto.UUID.cast(user_id),
         true <- id != me.id || {:error, :own_role},
         %User{} = user <- repo().get(User, id) do
      Dwarpal.Platform.revoke(user, role, actor: scope.user)
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_found}
    end
  end

  defp within_reach(%Scope{user: me}, role) do
    mine = Dwarpal.Platform.permissions(me)

    cond do
      role not in Permissions.platform_role_names() -> {:error, :unknown_role}
      mine == :all -> :ok
      true -> covered(mine, Permissions.for_platform_roles([role]))
    end
  end

  defp covered(_mine, :all), do: {:error, :forbidden}

  defp covered(mine, theirs),
    do: if(MapSet.subset?(theirs, mine), do: :ok, else: {:error, :forbidden})

  defp confirmed(email) do
    case Accounts.get_user_by_email(String.trim(to_string(email))) do
      nil -> {:error, :user_not_found}
      %User{confirmed_at: nil} -> {:error, :unconfirmed}
      user -> {:ok, user}
    end
  end

  ## Internals

  defp with_user(scope, id, fun) do
    with :ok <- ensure(scope, "platform_users:manage"),
         {:ok, id} <- Ecto.UUID.cast(id),
         %User{} = user <- Tenant.system(fn -> repo().get(User, id) end) do
      fun.(user)
    else
      {:error, :forbidden} -> {:error, :forbidden}
      _ -> {:error, :not_found}
    end
  end

  defp ensure(scope, permission) do
    if Dwarpal.platform_can?(scope, permission), do: :ok, else: {:error, :forbidden}
  end

  defp transact(fun), do: Tenant.system(fn -> repo().transaction(fun) end)

  # Open pages close once the sessions are gone for good, not before.
  defp disconnect({:ok, {user, tokens}}) do
    Dwarpal.Auth.disconnect_sessions(tokens)
    {:ok, user}
  end

  defp disconnect(error), do: error

  defp update_user(user, changes) do
    Tenant.system(fn -> user |> Ecto.Changeset.change(changes) |> repo().update!() end)
  end

  defp audit(scope, action, target) do
    Audit.log(action, actor: scope.user, metadata: %{"target_id" => target.id})
  end

  defp search_where(queryable, query, _fields) when query in [nil, ""], do: queryable

  defp search_where(queryable, query, fields) do
    like = "%" <> escape_like(query) <> "%"

    Enum.reduce(fields, queryable, fn field, acc ->
      or_where(acc, [r], ilike(field(r, ^field), ^like))
    end)
  end

  defp escape_like(query) do
    query
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
