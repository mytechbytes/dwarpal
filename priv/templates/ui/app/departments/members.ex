defmodule @@APP_MODULE@@.Departments.Members do
  @moduledoc """
  Who is in which department, and in which of its roles.

  A person can be in many departments, with one role in each, and exactly one
  of them is their primary department. The first department a person joins
  becomes primary; if the primary one is removed they have none until
  `set_primary/3` picks one, and the next department they join becomes primary.

  A role may have a cap (`max_members`, see `@@APP_MODULE@@.Departments.Roles`).
  Adding someone to a full role returns `{:error, :role_full}`. The role's row
  is locked while the people are counted, so two people added at the same moment
  cannot both take the last place.

  Only people who are already members of the workspace can be added. An
  archived department or role takes no new people. People are named by user id.
  Same access and switch as `@@APP_MODULE@@.Departments`: reading is open to members,
  changing needs `departments:manage`, and changes are logged to `Dwarpal.Audit`.
  """
  import Ecto.Query, warn: false

  alias Dwarpal.{Audit, Query, Scope, Tenant}
  alias @@APP_MODULE@@.Departments
  alias @@APP_MODULE@@.Departments.{Department, Member, Role, Roles, Grants}
  alias Dwarpal.Workspaces.Membership

  @type error ::
          Departments.error()
          | :not_a_member
          | :already_member
          | :role_mismatch
          | :role_full

  defp repo, do: @@APP_MODULE@@.Repo

  @doc """
  The people in a department, oldest first, each with `role`, `department` and
  the workspace `membership` (with its user) loaded. With `include_descendants:
  true` it also lists the people in departments below this one.
  """
  @spec list(Scope.t(), Ecto.UUID.t(), keyword()) :: [Member.t()]
  def list(%Scope{} = scope, department_id, opts \\ []) do
    case Departments.cast_id(department_id) do
      nil ->
        []

      id ->
        ids =
          if opts[:include_descendants],
            do: [id | scope |> Departments.descendants(id, status: :all) |> Enum.map(& &1.id)],
            else: [id]

        read(scope, fn ->
          Member
          |> Query.scoped(scope)
          |> where([m], m.department_id in ^ids)
          |> order_by([m], asc: m.inserted_at, asc: m.id)
          |> preload([:role, :department, membership: :user])
          |> repo().all()
        end)
    end
  end

  @doc """
  The departments a person is in, primary first and then by department name,
  each with `department` and `role` loaded. Empty for someone who is not a
  member of the workspace.
  """
  @spec for_user(Scope.t(), Ecto.UUID.t()) :: [Member.t()]
  def for_user(%Scope{} = scope, user_id) do
    case Departments.cast_id(user_id) do
      nil ->
        []

      user_id ->
        read(scope, fn ->
          Member
          |> Query.scoped(scope)
          |> join(:inner, [m], ms in Membership, on: ms.id == m.membership_id)
          |> join(:inner, [m], d in Department, on: d.id == m.department_id)
          |> where([m, ms], ms.user_id == ^user_id)
          |> order_by([m, ms, d], desc: m.is_primary, asc: d.name)
          |> preload([:department, :role])
          |> repo().all()
        end)
    end
  end

  @doc """
  Everyone's primary department, as `%{user_id => member}` with `department` and
  `role` loaded. People with no primary department are left out. One query, for
  screens that list many people.
  """
  @spec primaries(Scope.t()) :: %{Ecto.UUID.t() => Member.t()}
  def primaries(%Scope{} = scope) do
    read(scope, fn ->
      Member
      |> Query.scoped(scope)
      |> where([m], m.is_primary)
      |> join(:inner, [m], ms in Membership, on: ms.id == m.membership_id)
      |> select([m, ms], {ms.user_id, m})
      |> preload([:department, :role])
      |> repo().all()
      |> Map.new()
    end)
  end

  @doc """
  The departments each person is in, as `%{user_id => [department_id]}`. People in
  none are left out. One query, for screens that list many people.
  """
  @spec department_ids(Scope.t()) :: %{Ecto.UUID.t() => [Ecto.UUID.t()]}
  def department_ids(%Scope{} = scope) do
    read(scope, fn ->
      Member
      |> Query.scoped(scope)
      |> join(:inner, [m], ms in Membership, on: ms.id == m.membership_id)
      |> select([m, ms], {ms.user_id, m.department_id})
      |> repo().all()
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    end)
  end

  @doc "How many people are in each department, as `%{department_id => count}`."
  @spec counts(Scope.t()) :: %{Ecto.UUID.t() => non_neg_integer()}
  def counts(%Scope{} = scope) do
    read(scope, fn ->
      Member
      |> Query.scoped(scope)
      |> group_by([m], m.department_id)
      |> select([m], {m.department_id, count(m.id)})
      |> repo().all()
      |> Map.new()
    end)
  end

  @doc """
  Adds a person to a department in one of its roles. Needs
  `departments:manage`. Option `:primary` (default `false`) makes it their
  primary department; it also becomes primary when they have none.

  Besides `:forbidden` and `:not_found`: `:archived` (the
  department or role is archived), `:not_a_member` (not in the workspace),
  `:already_member` (already in this department), `:role_mismatch` (the role is
  from another department) and `:role_full`.
  """
  @spec add(Scope.t(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), keyword()) ::
          {:ok, Member.t()} | {:error, error()}
  def add(%Scope{} = scope, department_id, user_id, role_id, opts \\ []) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- Departments.require_manage(scope) do
      result =
        Departments.transact(scope, fn ->
          with %Role{} = role <- Roles.fetch_locked(scope, role_id) || {:error, :not_found},
               %Department{} = department <-
                 Departments.fetch(scope, department_id) || {:error, :not_found},
               :ok <- role_in(role, department),
               :ok <- active(department, role),
               :ok <- Grants.allow(scope, Grants.roles_of(scope, department.id)),
               {:ok, membership} <- membership(scope, user_id),
               :ok <- not_in(department, membership),
               :ok <- room_in(role) do
            primary? = opts[:primary] == true or not has_primary?(membership)
            if primary?, do: clear_primary(membership)

            with {:ok, member} <-
                   repo().insert(%Member{
                     workspace_id: workspace_id,
                     department_id: department.id,
                     department_role_id: role.id,
                     membership_id: membership.id,
                     is_primary: primary?
                   }) do
              {:ok, {member, Grants.recompute(scope)}}
            end
          end
        end)

      with {:ok, {member, changed}} <- result do
        Grants.announce(scope, changed)
        log("department_member.added", scope, member, user_id, %{primary: member.is_primary})
        {:ok, member}
      end
    end
  end

  @doc """
  Gives a person another role in a department they are in. Needs
  `departments:manage`. The same checks as `add/5` apply to the new role.
  Choosing the role they already have changes nothing.
  """
  @spec change_role(Scope.t(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, Member.t()} | {:error, error()}
  def change_role(%Scope{} = scope, department_id, user_id, role_id) do
    with :ok <- Departments.require_manage(scope) do
      result =
        Departments.transact(scope, fn ->
          with %Role{} = role <- Roles.fetch_locked(scope, role_id) || {:error, :not_found},
               %Member{} = member <- find(scope, department_id, user_id),
               %Department{} = department <-
                 Departments.fetch(scope, department_id) || {:error, :not_found},
               :ok <- role_in(role, department) do
            if member.department_role_id == role.id do
              {:ok, {member, nil}}
            else
              with :ok <- active(department, role),
                   :ok <- room_in(role) do
                {:ok, updated} =
                  member |> Ecto.Changeset.change(department_role_id: role.id) |> repo().update()

                {:ok, {updated, member.department_role_id}}
              end
            end
          end
        end)

      case result do
        {:ok, {member, nil}} ->
          {:ok, member}

        {:ok, {member, was}} ->
          log("department_member.role_changed", scope, member, user_id, %{from_role_id: was})
          {:ok, member}

        error ->
          error
      end
    end
  end

  @doc """
  Makes a department the person's primary one, and clears the flag on the one
  that was. Needs `departments:manage`. `{:error, :not_found}` when they are not
  in that department.
  """
  @spec set_primary(Scope.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, Member.t()} | {:error, error()}
  def set_primary(%Scope{} = scope, department_id, user_id) do
    with :ok <- Departments.require_manage(scope) do
      result =
        Departments.transact(scope, fn ->
          with %Member{} = member <- find(scope, department_id, user_id) do
            if member.is_primary do
              {:ok, {member, false}}
            else
              clear_primary(%{id: member.membership_id})

              {:ok, updated} =
                member |> Ecto.Changeset.change(is_primary: true) |> repo().update()

              {:ok, {updated, true}}
            end
          end
        end)

      case result do
        {:ok, {member, true}} ->
          log("department_member.primary_changed", scope, member, user_id)
          {:ok, member}

        {:ok, {member, false}} ->
          {:ok, member}

        error ->
          error
      end
    end
  end

  @doc """
  Takes a person out of a department. Needs `departments:manage`. If it was
  their primary department they have none afterwards. `{:error, :not_found}`
  when they are not in it.
  """
  @spec remove(Scope.t(), Ecto.UUID.t(), Ecto.UUID.t()) :: {:ok, Member.t()} | {:error, error()}
  def remove(%Scope{} = scope, department_id, user_id) do
    with :ok <- Departments.require_manage(scope) do
      result =
        Departments.transact(scope, fn ->
          with %Member{} = member <- find(scope, department_id, user_id),
               :ok <- Grants.allow(scope, Grants.roles_of(scope, department_id)) do
            member = repo().delete!(member)
            {:ok, {member, Grants.recompute(scope)}}
          end
        end)

      with {:ok, {member, changed}} <- result do
        Grants.announce(scope, changed)

        log("department_member.removed", scope, member, user_id, %{was_primary: member.is_primary})

        {:ok, member}
      end
    end
  end

  ## Helpers

  defp read(scope, fun) do
    {:ok, result} = Tenant.transaction(scope, fun)
    result
  end

  defp role_in(%Role{department_id: id}, %Department{id: id}), do: :ok
  defp role_in(_role, _department), do: {:error, :role_mismatch}

  defp active(department, role) do
    if Department.archived?(department) or Role.archived?(role),
      do: {:error, :archived},
      else: :ok
  end

  defp membership(scope, user_id) do
    with id when is_binary(id) <- Departments.cast_id(user_id),
         %Membership{} = membership <-
           Membership |> Query.scoped(scope) |> where([m], m.user_id == ^id) |> repo().one() do
      {:ok, membership}
    else
      _ -> {:error, :not_a_member}
    end
  end

  defp not_in(department, membership) do
    exists? =
      repo().exists?(
        from m in Member,
          where: m.department_id == ^department.id and m.membership_id == ^membership.id
      )

    if exists?, do: {:error, :already_member}, else: :ok
  end

  defp room_in(%Role{max_members: nil}), do: :ok

  defp room_in(%Role{max_members: max} = role),
    do: if(Roles.holders(role.id) >= max, do: {:error, :role_full}, else: :ok)

  defp has_primary?(membership) do
    repo().exists?(from m in Member, where: m.membership_id == ^membership.id and m.is_primary)
  end

  defp clear_primary(membership) do
    repo().update_all(
      from(m in Member, where: m.membership_id == ^membership.id and m.is_primary),
      set: [is_primary: false]
    )
  end

  # The row for a person in a department, or `{:error, :not_found}`.
  defp find(scope, department_id, user_id) do
    with department when is_binary(department) <- Departments.cast_id(department_id),
         user when is_binary(user) <- Departments.cast_id(user_id),
         %Member{} = member <-
           Member
           |> Query.scoped(scope)
           |> join(:inner, [m], ms in Membership, on: ms.id == m.membership_id)
           |> where([m, ms], m.department_id == ^department and ms.user_id == ^user)
           |> repo().one() do
      member
    else
      _ -> {:error, :not_found}
    end
  end

  defp log(action, scope, member, user_id, extra \\ %{}) do
    Audit.log(action,
      workspace: Query.workspace_id!(scope),
      actor: scope.user,
      metadata:
        Map.merge(
          %{
            department_id: member.department_id,
            role_id: member.department_role_id,
            user_id: user_id
          },
          extra
        )
    )
  end
end
