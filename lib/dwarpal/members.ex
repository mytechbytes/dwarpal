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
  alias Dwarpal.Accounts.{User, UserToken}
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
          | :cannot_sign_in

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
            not manager?(actor) ->
              repo().rollback(:forbidden)

            is_nil(member) ->
              repo().rollback(:not_found)

            not within_reach?(scope, actor, Membership.all_roles(member), roles) ->
              repo().rollback(:forbidden)

            drops_last_owner?(member, roles, owners) ->
              repo().rollback(:last_owner)

            owner_blocked?(member, roles) ->
              repo().rollback(:cannot_sign_in)

            true ->
              member |> Ecto.Changeset.change(roles: roles) |> repo().update!()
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
  Records someone who works in the workspace and cannot sign in (yet): a
  `:name`, an optional contact `:email` and their `:roles` (never `"owner"`).
  They count towards seats and can be put in departments and reporting lines.
  Needs `members:manage` and the reach to give those roles.

  `{:error, :email_taken}` when the address already has an account: invite that
  person instead. The address is not reserved; see `invite_to_sign_in/4`.
  """
  @spec create_person(Scope.t(), map()) ::
          {:ok, Membership.t()} | {:error, error() | :email_taken | Ecto.Changeset.t()}
  def create_person(%Scope{} = scope, attrs) do
    workspace_id = Query.workspace_id!(scope)
    attrs = Map.new(attrs, fn {key, value} -> {to_string(key), value} end)
    email = attrs["email"] |> to_string() |> String.trim()
    roles = attrs["roles"] || ["member"]

    changeset =
      User.person_changeset(%User{}, %{name: attrs["name"], contact_email: email})

    with :ok <- require_manage(scope),
         {:ok, roles} <- validate_roles(scope, roles),
         true <- @owner not in roles || {:error, :forbidden},
         :ok <- check_grant(scope, roles),
         {:ok, _} <- Ecto.Changeset.apply_action(changeset, :insert),
         :ok <- address_free(email),
         {:ok, member} <- insert_person(scope, workspace_id, changeset, email, roles) do
      Dwarpal.Audit.log("member.added",
        workspace: workspace_id,
        actor: scope.user,
        metadata: %{user_id: member.user_id, roles: roles}
      )

      Callbacks.notify(:member_joined, [scope.workspace, member.user])
      {:ok, member}
    end
  end

  defp insert_person(scope, workspace_id, changeset, email, roles) do
    Tenant.transaction(scope, fn ->
      with :ok <- Dwarpal.Plans.check_seat(workspace_id, email) do
        user = repo().insert!(changeset)

        member =
          repo().insert!(%Membership{workspace_id: workspace_id, user_id: user.id, roles: roles})

        %{member | user: user}
      else
        {:error, reason} -> repo().rollback(reason)
      end
    end)
  end

  defp address_free(""), do: :ok

  defp address_free(email),
    do: if(Dwarpal.Accounts.get_user_by_email(email), do: {:error, :email_taken}, else: :ok)

  @doc """
  Emails someone added with `create_person/2` a link that gives them `email` to
  sign in with. `url_fun` turns the token into the link. The address becomes
  theirs only when they use it (`Dwarpal.Accounts.enable_sign_in/1`), within
  #{Dwarpal.Accounts.UserToken.enable_login_days()} days. Needs `members:manage`.
  """
  @spec invite_to_sign_in(Scope.t(), Ecto.UUID.t(), String.t(), (String.t() -> String.t())) ::
          {:ok, User.t()}
          | {:error, error() | :email_taken | :already_can_sign_in | Ecto.Changeset.t()}
  def invite_to_sign_in(%Scope{} = scope, user_id, email, url_fun) when is_function(url_fun, 1) do
    email = email |> to_string() |> String.trim()

    with :ok <- require_manage(scope),
         {:ok, member} <- reachable(scope, user_id),
         user = Dwarpal.Accounts.get_user!(member.user_id),
         false <- User.can_sign_in?(user) && {:error, :already_can_sign_in},
         changeset = User.person_changeset(user, %{contact_email: email}),
         {:ok, _} <- Ecto.Changeset.apply_action(changeset, :update),
         true <- email != "" || {:error, :not_found},
         :ok <- address_free(email) do
      user = repo().update!(changeset)
      {token, row} = UserToken.build_email_token(user, "enable_login", email)
      repo().delete_all(UserToken.by_user_and_contexts_query(user, ["enable_login"]))
      repo().insert!(row)

      Dwarpal.Accounts.UserNotifier.deliver_invitation(
        email,
        scope.workspace,
        scope.user,
        url_fun.(token),
        DateTime.add(DateTime.utc_now(), UserToken.enable_login_days(), :day)
      )

      {:ok, user}
    end
  end

  @doc """
  Switches off a member's access to this workspace. Their account and their
  other workspaces are untouched. Not for yourself or an owner. Needs
  `members:manage` and every permission they hold.
  """
  @spec disable_access(Scope.t(), Ecto.UUID.t()) :: {:ok, Membership.t()} | {:error, error()}
  def disable_access(%Scope{} = scope, user_id),
    do: set_access(scope, user_id, DateTime.utc_now(:second), :disabled)

  @doc "Switches a member's access back on. See `disable_access/2`."
  @spec enable_access(Scope.t(), Ecto.UUID.t()) :: {:ok, Membership.t()} | {:error, error()}
  def enable_access(%Scope{} = scope, user_id), do: set_access(scope, user_id, nil, :roles)

  defp set_access(scope, user_id, at, change) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- require_manage(scope),
         {:ok, user_id} <- cast_id(user_id),
         :ok <- not_self(scope, user_id),
         {:ok, member} <- reachable(scope, user_id),
         true <- @owner not in member.roles || {:error, :forbidden} do
      {:ok, member} =
        Tenant.transaction(scope, fn ->
          member |> Ecto.Changeset.change(login_disabled_at: at) |> repo().update!()
        end)

      Events.membership_changed(workspace_id, user_id, change)

      action = if at, do: "member.access_disabled", else: "member.access_enabled"

      Dwarpal.Audit.log(action,
        workspace: workspace_id,
        actor: scope.user,
        metadata: %{user_id: user_id}
      )

      {:ok, member}
    end
  end

  # A member whose every role the acting user could give.
  defp reachable(scope, user_id) do
    with {:ok, member} <- get(scope, user_id),
         :ok <- check_grant(scope, Membership.all_roles(member)) do
      {:ok, member}
    end
  end

  # An owner has to be able to get in.
  defp owner_blocked?(member, roles) do
    @owner in roles and @owner not in member.roles and
      (member.login_disabled_at != nil or
         not User.can_sign_in?(Dwarpal.Accounts.get_user!(member.user_id)))
  end

  @doc """
  Chooses which of their roles the signed-in member acts in (`role_switching:
  true`). Their permissions are those of that role alone until they choose
  again. `{:error, :forbidden}` for a role they do not hold, and
  `{:error, :disabled}` with switching off.
  """
  @spec switch_role(Scope.t(), String.t()) ::
          {:ok, Membership.t()} | {:error, :disabled | :forbidden}
  def switch_role(%Scope{user: %{id: user_id}} = scope, role) when is_binary(role) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- require_switching(),
         {:ok, %Membership{} = member} <- get(scope, user_id),
         true <- role in Membership.all_roles(member) || {:error, :forbidden} do
      {:ok, member} =
        Tenant.transaction(scope, fn ->
          member |> Ecto.Changeset.change(active_role: role) |> repo().update!()
        end)

      Events.membership_changed(workspace_id, user_id, :roles)
      {:ok, member}
    else
      {:error, :disabled} -> {:error, :disabled}
      _ -> {:error, :forbidden}
    end
  end

  defp require_switching,
    do: if(Dwarpal.Config.get(:role_switching), do: :ok, else: {:error, :disabled})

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
            is_nil(actor) or scope.acting_role not in [nil, @owner] -> repo().rollback(:forbidden)
            is_nil(target) -> repo().rollback(:not_found)
            owner_blocked?(target, [@owner]) -> repo().rollback(:cannot_sign_in)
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
            not manager?(actor) ->
              repo().rollback(:forbidden)

            is_nil(member) ->
              repo().rollback(:not_found)

            not within_reach?(scope, actor, Membership.all_roles(member), []) ->
              repo().rollback(:forbidden)

            drops_last_owner?(member, [], owners) ->
              repo().rollback(:last_owner)

            true ->
              repo().delete!(member)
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
    Dwarpal.Accounts.delete_if_orphaned([user.id])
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
      select: m
    )
    |> repo().one()
    |> case do
      nil -> nil
      %{login_disabled_at: %DateTime{}} -> nil
      member -> Permissions.for_roles(roles_in_force(scope, member), custom_table(scope))
    end
  end

  defp actor_permissions(_scope), do: nil

  # Their saved roles, narrowed to the one they are acting in.
  defp roles_in_force(%Scope{acting_role: nil}, member), do: Membership.all_roles(member)

  defp roles_in_force(%Scope{acting_role: role}, member),
    do: Enum.filter(Membership.all_roles(member), &(&1 == role))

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
