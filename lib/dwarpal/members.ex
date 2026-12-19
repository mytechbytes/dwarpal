defmodule Dwarpal.Members do
  @moduledoc """
  Who is in a workspace and with which roles: list, change roles, remove, and
  leave. Inviting people is in `Dwarpal.Invitations`; this is the part that
  keeps access safe.

  Rules enforced here:

    * Changing roles and removing others needs the `members:manage` permission,
      read again from the database for each change, so a stale scope cannot
      be used after the user was demoted.
    * Nobody can give a role, or change or remove a member, beyond what their
      own roles allow. An admin cannot make anyone an owner, or touch an owner,
      because that would be more access than the admin holds.
    * The last owner cannot be demoted, removed or leave (RP-07), even when two
      people try at the same time: the owners are locked while the check runs.
    * A personal workspace cannot be left.

  When something changes, open pages of that user are told (see
  `Dwarpal.Events`) and `member_removed` is sent to the callbacks module.

  Members are named by user id. Every function takes the acting
  `Dwarpal.Scope`, which must be inside a workspace.
  """

  import Ecto.Query, warn: false

  alias Dwarpal.{Callbacks, Events, Permissions, Query, Scope, Tenant}
  alias Dwarpal.Workspaces.Membership

  @owner "owner"

  @type error ::
          :forbidden
          | :not_found
          | :unknown_role
          | :roles_required
          | :last_owner
          | :cannot_remove_self
          | :cannot_transfer_to_self
          | :personal_workspace

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc "The workspace's members with their users, oldest first. Any member may list them."
  @spec list(Scope.t()) :: [Membership.t()]
  def list(%Scope{} = scope) do
    {:ok, members} =
      Tenant.transaction(scope, fn ->
        Membership
        |> Query.scoped(scope)
        |> order_by([m], asc: m.inserted_at, asc: m.id)
        |> preload(:user)
        |> repo().all()
      end)

    members
  end

  @doc "The membership of a user in the scope's workspace."
  @spec get(Scope.t(), Ecto.UUID.t()) :: {:ok, Membership.t()} | {:error, :not_found}
  def get(%Scope{} = scope, user_id) do
    Query.workspace_id!(scope)

    with {:ok, user_id} <- Ecto.UUID.cast(user_id),
         {:ok, %Membership{} = member} <-
           Tenant.transaction(scope, fn ->
             Membership
             |> Query.scoped(scope)
             |> where([m], m.user_id == ^user_id)
             |> repo().one()
           end) do
      {:ok, member}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Sets a member's roles. `roles` are role names from config, with at least one.
  """
  @spec change_roles(Scope.t(), Ecto.UUID.t(), [String.t()]) ::
          {:ok, Membership.t()} | {:error, error()}
  def change_roles(%Scope{} = scope, user_id, roles) when is_list(roles) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- require_manage(scope),
         {:ok, roles} <- validate_roles(scope, roles),
         {:ok, user_id} <- cast_id(user_id) do
      result =
        Tenant.transaction(scope, fn ->
          {member, owners} = lock_member(workspace_id, user_id)
          actor = actor_permissions(scope)

          cond do
            not manager?(actor) -> repo().rollback(:forbidden)
            is_nil(member) -> repo().rollback(:not_found)
            not within_reach?(scope, actor, member.roles, roles) -> repo().rollback(:forbidden)
            drops_last_owner?(member, roles, owners) -> repo().rollback(:last_owner)
            true -> member |> Ecto.Changeset.change(roles: roles) |> repo().update!()
          end
        end)

      with {:ok, member} <- result do
        Events.membership_changed(workspace_id, user_id, :roles)

        Dwarpal.Audit.log("member.roles_changed",
          workspace: workspace_id,
          actor: scope.user,
          metadata: %{user_id: user_id, roles: member.roles}
        )

        {:ok, member}
      end
    end
  end

  @doc """
  Transfers ownership to another member (WS-09).

  Only an owner may call this. The target gains the `owner` role; the acting
  owner steps down, keeping their other roles. If `owner` was the acting user's
  only role, pass `:outgoing_roles` with the role(s) they keep (for example
  `outgoing_roles: ["admin"]`); otherwise it is `:roles_required`. There is
  always an owner afterwards, so the last-owner rule is never tripped.

  Returns `{:ok, new_owner_membership}`.
  """
  @spec transfer_ownership(Scope.t(), Ecto.UUID.t(), keyword()) ::
          {:ok, Membership.t()} | {:error, error()}
  def transfer_ownership(%Scope{} = scope, new_owner_user_id, opts \\ []) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- require_user(scope),
         {:ok, new_owner_id} <- cast_id(new_owner_user_id),
         :ok <- not_self_transfer(scope, new_owner_id) do
      result =
        Tenant.transaction(scope, fn ->
          {target, owners} = lock_member(workspace_id, new_owner_id)
          actor = Enum.find(owners, &(&1.user_id == scope.user.id))

          cond do
            is_nil(actor) -> repo().rollback(:forbidden)
            is_nil(target) -> repo().rollback(:not_found)
            true -> do_transfer(scope, actor, target, opts)
          end
        end)

      with {:ok, {new_owner, old_owner}} <- result do
        Events.membership_changed(workspace_id, new_owner.user_id, :roles)
        Events.membership_changed(workspace_id, old_owner.user_id, :roles)

        Dwarpal.Audit.log("member.ownership_transferred",
          workspace: workspace_id,
          actor: scope.user,
          metadata: %{from_user_id: old_owner.user_id, to_user_id: new_owner.user_id}
        )

        {:ok, new_owner}
      end
    end
  end

  # Inside the locked transaction: promote the target and step the actor down.
  defp do_transfer(scope, actor, target, opts) do
    kept = opts[:outgoing_roles] || actor.roles -- [@owner]

    case validate_roles(scope, kept) do
      {:ok, kept} ->
        new_owner =
          target
          |> Ecto.Changeset.change(roles: Enum.uniq([@owner | target.roles]))
          |> repo().update!()

        old_owner = actor |> Ecto.Changeset.change(roles: kept) |> repo().update!()
        {new_owner, old_owner}

      {:error, reason} ->
        repo().rollback(reason)
    end
  end

  @doc "Removes another member from the workspace."
  @spec remove(Scope.t(), Ecto.UUID.t()) :: {:ok, Membership.t()} | {:error, error()}
  def remove(%Scope{} = scope, user_id) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- require_manage(scope),
         {:ok, user_id} <- cast_id(user_id),
         :ok <- not_self(scope, user_id) do
      result =
        Tenant.transaction(scope, fn ->
          {member, owners} = lock_member(workspace_id, user_id)
          actor = actor_permissions(scope)

          cond do
            not manager?(actor) -> repo().rollback(:forbidden)
            is_nil(member) -> repo().rollback(:not_found)
            not within_reach?(scope, actor, member.roles, []) -> repo().rollback(:forbidden)
            drops_last_owner?(member, [], owners) -> repo().rollback(:last_owner)
            true -> repo().delete!(member)
          end
        end)

      finish_removal(result, scope, :removed)
    end
  end

  @doc """
  The signed-in user leaves the scope's workspace. No permission is needed. The
  last owner has to hand over ownership first.
  """
  @spec leave(Scope.t()) :: {:ok, Membership.t()} | {:error, error()}
  def leave(%Scope{user: nil} = scope) do
    Query.workspace_id!(scope)
    {:error, :not_found}
  end

  def leave(%Scope{user: user, workspace: workspace} = scope) do
    workspace_id = Query.workspace_id!(scope)

    if workspace.personal_user_id == user.id do
      {:error, :personal_workspace}
    else
      result =
        Tenant.transaction(scope, fn ->
          {member, owners} = lock_member(workspace_id, user.id)

          cond do
            is_nil(member) -> repo().rollback(:not_found)
            drops_last_owner?(member, [], owners) -> repo().rollback(:last_owner)
            true -> repo().delete!(member)
          end
        end)

      finish_removal(result, scope, :left)
    end
  end

  ## Reporting lines

  @doc """
  Makes `manager_user_id` the manager of `user_id`. Each member has at most one
  manager, who must be another member of the same workspace; setting a manager
  replaces the old one. Needs `departments:manage`, and departments must be on
  (see `Dwarpal.Departments`).

  Returns `{:ok, membership}`, or `{:error, reason}`: `:not_found` when `user_id`
  is not a member, `:not_a_member` when the manager is not, `:self_manager` for
  the same person, `:cycle` when the manager already reports to `user_id`
  directly or through others.
  """
  @spec set_manager(Scope.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, Membership.t()}
          | {:error, error() | :disabled | :not_a_member | :self_manager | :cycle}
  def set_manager(%Scope{} = scope, user_id, manager_user_id) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- Dwarpal.Departments.require_enabled(),
         :ok <- Dwarpal.Departments.require_manage(scope),
         {:ok, user_id} <- cast_id(user_id) do
      result =
        Dwarpal.Departments.transact(scope, fn ->
          Dwarpal.Departments.lock_tree(workspace_id, "reporting")

          with %Membership{} = member <- member_of(scope, user_id) || {:error, :not_found},
               %Membership{} = manager <-
                 member_of(scope, manager_user_id) || {:error, :not_a_member},
               :ok <- not_own_manager(member, manager),
               :ok <- no_loop(scope, member, manager) do
            if member.manager_membership_id == manager.id do
              {:ok, {member, nil, false}}
            else
              {:ok, updated} =
                member
                |> Ecto.Changeset.change(manager_membership_id: manager.id)
                |> repo().update()

              {:ok, {updated, manager, true}}
            end
          end
        end)

      with {:ok, {member, manager, changed?}} <- result do
        if changed? do
          Dwarpal.Audit.log("member.manager_set",
            workspace: workspace_id,
            actor: scope.user,
            metadata: %{user_id: user_id, manager_user_id: manager.user_id}
          )
        end

        {:ok, member}
      end
    end
  end

  @doc """
  Clears a member's manager. Needs `departments:manage`. Clearing when there is
  none changes nothing.
  """
  @spec clear_manager(Scope.t(), Ecto.UUID.t()) ::
          {:ok, Membership.t()} | {:error, error() | :disabled}
  def clear_manager(%Scope{} = scope, user_id) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- Dwarpal.Departments.require_enabled(),
         :ok <- Dwarpal.Departments.require_manage(scope),
         {:ok, user_id} <- cast_id(user_id) do
      result =
        Dwarpal.Departments.transact(scope, fn ->
          Dwarpal.Departments.lock_tree(workspace_id, "reporting")

          with %Membership{} = member <- member_of(scope, user_id) || {:error, :not_found} do
            if member.manager_membership_id do
              {:ok, updated} =
                member |> Ecto.Changeset.change(manager_membership_id: nil) |> repo().update()

              {:ok, {updated, member.manager_membership_id}}
            else
              {:ok, {member, nil}}
            end
          end
        end)

      with {:ok, {member, was}} <- result do
        if was do
          Dwarpal.Audit.log("member.manager_cleared",
            workspace: workspace_id,
            actor: scope.user,
            metadata: %{user_id: user_id}
          )
        end

        {:ok, member}
      end
    end
  end

  @doc """
  A member's manager, with the user loaded: `{:ok, membership}`, or `{:ok, nil}`
  for someone with no manager. `{:error, :not_found}` when `user_id` is not a
  member. Any member may ask.
  """
  @spec manager(Scope.t(), Ecto.UUID.t()) :: {:ok, Membership.t() | nil} | {:error, :not_found}
  def manager(%Scope{} = scope, user_id) do
    case read_reporting(scope) do
      {by_id, by_user} ->
        with id when is_binary(id) <- cast_uuid(user_id),
             %Membership{} = member <- by_user[id] do
          {:ok, by_id[member.manager_membership_id]}
        else
          _ -> {:error, :not_found}
        end
    end
  end

  @doc "The people who report directly to a member, with users loaded. Empty if unknown."
  @spec direct_reports(Scope.t(), Ecto.UUID.t()) :: [Membership.t()]
  def direct_reports(%Scope{} = scope, user_id) do
    {_by_id, by_user} = reports = read_reporting(scope)

    with id when is_binary(id) <- cast_uuid(user_id),
         %Membership{} = member <- by_user[id] do
      reports |> reports_of(member.id) |> Enum.sort_by(&{&1.inserted_at, &1.id})
    else
      _ -> []
    end
  end

  @doc """
  Everyone below a member, at any depth, with users loaded, oldest first. Empty
  if unknown.
  """
  @spec all_reports(Scope.t(), Ecto.UUID.t()) :: [Membership.t()]
  def all_reports(%Scope{} = scope, user_id) do
    {_by_id, by_user} = reports = read_reporting(scope)

    with id when is_binary(id) <- cast_uuid(user_id),
         %Membership{} = member <- by_user[id] do
      reports |> collect_reports([member.id], []) |> Enum.sort_by(&{&1.inserted_at, &1.id})
    else
      _ -> []
    end
  end

  @doc """
  The people above a member: the manager first, then theirs, up to the top.
  Empty for someone with no manager, or an unknown member.
  """
  @spec reporting_chain(Scope.t(), Ecto.UUID.t()) :: [Membership.t()]
  def reporting_chain(%Scope{} = scope, user_id) do
    {by_id, by_user} = read_reporting(scope)

    with id when is_binary(id) <- cast_uuid(user_id),
         %Membership{} = member <- by_user[id] do
      walk_up(by_id, member, [])
    else
      _ -> []
    end
  end

  # Everyone in the workspace with users loaded, as `{by_membership_id, by_user_id}`.
  defp read_reporting(scope) do
    {:ok, members} =
      Tenant.transaction(scope, fn ->
        Membership |> Query.scoped(scope) |> preload(:user) |> repo().all()
      end)

    {Map.new(members, &{&1.id, &1}), Map.new(members, &{&1.user_id, &1})}
  end

  defp reports_of({by_id, _by_user}, membership_id),
    do: Enum.filter(Map.values(by_id), &(&1.manager_membership_id == membership_id))

  defp collect_reports(_reports, [], acc), do: acc

  defp collect_reports(reports, [id | rest], acc) do
    direct = reports_of(reports, id)
    collect_reports(reports, Enum.map(direct, & &1.id) ++ rest, direct ++ acc)
  end

  defp walk_up(by_id, member, acc) do
    case by_id[member.manager_membership_id] do
      nil -> Enum.reverse(acc)
      manager -> walk_up(by_id, manager, [manager | acc])
    end
  end

  defp cast_uuid(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  defp member_of(scope, user_id) do
    with id when is_binary(id) <- cast_uuid(user_id) do
      Membership |> Query.scoped(scope) |> where([m], m.user_id == ^id) |> repo().one()
    end
  end

  defp not_own_manager(%{id: id}, %{id: id}), do: {:error, :self_manager}
  defp not_own_manager(_member, _manager), do: :ok

  # Refuses a manager who already reports, at any depth, to the member.
  defp no_loop(scope, member, manager) do
    managers =
      Membership
      |> Query.scoped(scope)
      |> select([m], {m.id, m.manager_membership_id})
      |> repo().all()
      |> Map.new()

    if reaches?(managers, manager.id, member.id), do: {:error, :cycle}, else: :ok
  end

  defp reaches?(_managers, nil, _target), do: false
  defp reaches?(_managers, target, target), do: true
  defp reaches?(managers, id, target), do: reaches?(managers, Map.get(managers, id), target)

  @doc false
  # Whether the acting user may hand out these roles, using their roles as saved
  # now. Used by invitations, which grant roles the same way `change_roles/3` does.
  @spec check_grant(Scope.t(), [String.t()]) :: :ok | {:error, :forbidden}
  def check_grant(%Scope{} = scope, roles) do
    {:ok, result} =
      Tenant.transaction(scope, fn ->
        actor = actor_permissions(scope)

        if manager?(actor) and within_reach?(scope, actor, [], roles),
          do: :ok,
          else: {:error, :forbidden}
      end)

    result
  end

  @doc false
  # Whether the acting user holds `permission` through their roles as saved now.
  @spec check_permission(Scope.t(), String.t()) :: :ok | {:error, :forbidden}
  def check_permission(%Scope{} = scope, permission) do
    {:ok, result} =
      Tenant.transaction(scope, fn ->
        case actor_permissions(scope) do
          :all -> :ok
          nil -> {:error, :forbidden}
          held -> if MapSet.member?(held, permission), do: :ok, else: {:error, :forbidden}
        end
      end)

    result
  end

  @doc false
  # Role names are valid when they are config roles or the workspace's own custom
  # roles (RP-08). `context` is the acting scope or a workspace id; `nil` checks
  # config roles only.
  @spec validate_roles(Scope.t() | Ecto.UUID.t() | nil, [String.t()]) ::
          {:ok, [String.t()]} | {:error, :roles_required | :unknown_role}
  def validate_roles(context, roles) when is_list(roles) do
    roles = Enum.uniq(roles)
    known = Permissions.role_names() ++ custom_role_names(context)

    cond do
      roles == [] -> {:error, :roles_required}
      not Enum.all?(roles, &(&1 in known)) -> {:error, :unknown_role}
      true -> {:ok, roles}
    end
  end

  defp finish_removal({:ok, member}, scope, change) do
    workspace = scope.workspace
    user = Dwarpal.Accounts.get_user!(member.user_id)

    Events.membership_changed(workspace.id, member.user_id, change)

    Dwarpal.Audit.log("member.#{change}",
      workspace: workspace,
      actor: scope.user,
      metadata: %{user_id: member.user_id}
    )

    Callbacks.notify(:member_removed, [workspace, user])
    {:ok, member}
  end

  defp finish_removal({:error, reason}, _scope, _change), do: {:error, reason}

  ## Rules

  defp require_manage(scope),
    do: if(Dwarpal.can?(scope, "members:manage"), do: :ok, else: {:error, :forbidden})

  defp not_self(%Scope{user: %{id: id}}, id), do: {:error, :cannot_remove_self}
  defp not_self(_scope, _user_id), do: :ok

  defp require_user(%Scope{user: %{id: _}}), do: :ok
  defp require_user(_scope), do: {:error, :forbidden}

  defp not_self_transfer(%Scope{user: %{id: id}}, id), do: {:error, :cannot_transfer_to_self}
  defp not_self_transfer(_scope, _user_id), do: :ok

  defp cast_id(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> {:ok, id}
      :error -> {:error, :not_found}
    end
  end

  # The acting user's permissions as saved now, not as they were when the scope
  # was built, so someone demoted a moment ago cannot still act as before.
  defp actor_permissions(%Scope{user: %{id: user_id}, workspace: %{id: workspace_id}} = scope) do
    from(m in Membership,
      where: m.workspace_id == ^workspace_id and m.user_id == ^user_id,
      select: m.roles
    )
    |> repo().one()
    |> case do
      nil -> nil
      roles -> Permissions.for_roles(roles, custom_table(scope))
    end
  end

  defp actor_permissions(_scope), do: nil

  defp manager?(nil), do: false
  defp manager?(:all), do: true
  defp manager?(permissions), do: MapSet.member?(permissions, "members:manage")

  # The actor may only touch a member whose current roles, and the roles being
  # given, both fit inside the actor's own permissions. Custom roles (RP-08) are
  # resolved too, or a custom role's permissions would read as empty and slip
  # past the reach check.
  defp within_reach?(scope, actor, current_roles, new_roles) do
    table = custom_table(scope)

    Permissions.subset?(Permissions.for_roles(current_roles, table), actor) and
      Permissions.subset?(Permissions.for_roles(new_roles, table), actor)
  end

  # The scope's workspace custom roles as `%{name => [permission]}` (empty when
  # the feature is off or there is no workspace).
  defp custom_table(%Scope{workspace: %{id: id}}) when is_binary(id),
    do: Dwarpal.Roles.permission_table(id)

  defp custom_table(_scope), do: %{}

  defp custom_role_names(%Scope{workspace: %{id: id}}) when is_binary(id),
    do: Map.keys(Dwarpal.Roles.permission_table(id))

  defp custom_role_names(id) when is_binary(id), do: Map.keys(Dwarpal.Roles.permission_table(id))
  defp custom_role_names(_context), do: []

  defp drops_last_owner?(member, new_roles, owners) do
    @owner in member.roles and @owner not in new_roles and
      Enum.all?(owners, &(&1.id == member.id))
  end

  # Locks the target and every owner of the workspace until the transaction
  # ends, so two people cannot each remove "the other" last owner.
  defp lock_member(workspace_id, user_id) do
    owners =
      from(m in Membership,
        where: m.workspace_id == ^workspace_id and fragment("? = ANY(?)", @owner, m.roles),
        order_by: m.id,
        lock: "FOR UPDATE"
      )
      |> repo().all()

    member =
      Enum.find(owners, &(&1.user_id == user_id)) ||
        from(m in Membership,
          where: m.workspace_id == ^workspace_id and m.user_id == ^user_id,
          lock: "FOR UPDATE"
        )
        |> repo().one()

    {member, owners}
  end
end
