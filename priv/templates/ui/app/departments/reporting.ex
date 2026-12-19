defmodule @@APP_MODULE@@.Departments.Reporting do
  @moduledoc """
  Who reports to whom: one manager per person, another member of the same
  workspace. Separate from the department tree.

  Part of your application: edit it freely. Needs `departments:manage` to
  change a line; any member may read them.
  """
  import Ecto.Query, warn: false

  alias Dwarpal.{Audit, Query, Scope, Tenant}
  alias @@APP_MODULE@@.Departments
  alias @@APP_MODULE@@.Departments.Person

  @type error :: :forbidden | :not_found | :not_a_member | :self_manager | :cycle

  @doc """
  Makes `manager_user_id` the manager of `user_id`. Each member has at most one
  manager, who must be another member of the same workspace; setting a manager
  replaces the old one. Needs `departments:manage`.

  Returns `{:ok, membership}`, or `{:error, reason}`: `:not_found` when `user_id`
  is not a member, `:not_a_member` when the manager is not, `:self_manager` for
  the same person, `:cycle` when the manager already reports to `user_id`
  directly or through others.
  """
  @spec set_manager(Scope.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, Person.t()}
          | {:error, error() | :not_a_member | :self_manager | :cycle}
  def set_manager(%Scope{} = scope, user_id, manager_user_id) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- Departments.require_manage(scope),
         {:ok, user_id} <- cast_id(user_id) do
      result =
        Departments.transact(scope, fn ->
          Departments.lock_tree(workspace_id, "reporting")

          with %Person{} = member <- member_of(scope, user_id) || {:error, :not_found},
               %Person{} = manager <-
                 member_of(scope, manager_user_id) || {:error, :not_a_member},
               :ok <- not_own_manager(member, manager),
               :ok <- no_loop(scope, member, manager) do
            if member.manager_membership_id == manager.id do
              {:ok, {member, nil, false}}
            else
              {:ok, updated} =
                member
                |> Ecto.Changeset.change(manager_membership_id: manager.id)
                |> @@APP_MODULE@@.Repo.update()

              {:ok, {updated, manager, true}}
            end
          end
        end)

      with {:ok, {member, manager, changed?}} <- result do
        if changed? do
          Audit.log("member.manager_set",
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
          {:ok, Person.t()} | {:error, error()}
  def clear_manager(%Scope{} = scope, user_id) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- Departments.require_manage(scope),
         {:ok, user_id} <- cast_id(user_id) do
      result =
        Departments.transact(scope, fn ->
          Departments.lock_tree(workspace_id, "reporting")

          with %Person{} = member <- member_of(scope, user_id) || {:error, :not_found} do
            if member.manager_membership_id do
              {:ok, updated} =
                member
                |> Ecto.Changeset.change(manager_membership_id: nil)
                |> @@APP_MODULE@@.Repo.update()

              {:ok, {updated, member.manager_membership_id}}
            else
              {:ok, {member, nil}}
            end
          end
        end)

      with {:ok, {member, was}} <- result do
        if was do
          Audit.log("member.manager_cleared",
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
  @spec manager(Scope.t(), Ecto.UUID.t()) :: {:ok, Person.t() | nil} | {:error, :not_found}
  def manager(%Scope{} = scope, user_id) do
    case read_reporting(scope) do
      {by_id, by_user} ->
        with id when is_binary(id) <- cast_uuid(user_id),
             %Person{} = member <- by_user[id] do
          {:ok, by_id[member.manager_membership_id]}
        else
          _ -> {:error, :not_found}
        end
    end
  end

  @doc "The people who report directly to a member, with users loaded. Empty if unknown."
  @spec direct_reports(Scope.t(), Ecto.UUID.t()) :: [Person.t()]
  def direct_reports(%Scope{} = scope, user_id) do
    {_by_id, by_user} = reports = read_reporting(scope)

    with id when is_binary(id) <- cast_uuid(user_id),
         %Person{} = member <- by_user[id] do
      reports |> reports_of(member.id) |> Enum.sort_by(&{&1.inserted_at, &1.id})
    else
      _ -> []
    end
  end

  @doc """
  Everyone below a member, at any depth, with users loaded, oldest first. Empty
  if unknown.
  """
  @spec all_reports(Scope.t(), Ecto.UUID.t()) :: [Person.t()]
  def all_reports(%Scope{} = scope, user_id) do
    {_by_id, by_user} = reports = read_reporting(scope)

    with id when is_binary(id) <- cast_uuid(user_id),
         %Person{} = member <- by_user[id] do
      reports |> collect_reports([member.id], []) |> Enum.sort_by(&{&1.inserted_at, &1.id})
    else
      _ -> []
    end
  end

  @doc """
  The people above a member: the manager first, then theirs, up to the top.
  Empty for someone with no manager, or an unknown member.
  """
  @spec reporting_chain(Scope.t(), Ecto.UUID.t()) :: [Person.t()]
  def reporting_chain(%Scope{} = scope, user_id) do
    {by_id, by_user} = read_reporting(scope)

    with id when is_binary(id) <- cast_uuid(user_id),
         %Person{} = member <- by_user[id] do
      walk_up(by_id, member, [])
    else
      _ -> []
    end
  end

  @doc "`%{membership_id => manager_membership_id}` for everyone who has a manager."
  @spec manager_ids(Scope.t()) :: %{Ecto.UUID.t() => Ecto.UUID.t()}
  def manager_ids(%Scope{} = scope) do
    {:ok, pairs} =
      Tenant.transaction(scope, fn ->
        Person
        |> Query.scoped(scope)
        |> where([m], not is_nil(m.manager_membership_id))
        |> select([m], {m.id, m.manager_membership_id})
        |> @@APP_MODULE@@.Repo.all()
      end)

    Map.new(pairs)
  end

  @doc "Everyone in the workspace, oldest first, with users loaded."
  @spec people(Scope.t()) :: [Person.t()]
  def people(%Scope{} = scope) do
    {:ok, people} =
      Tenant.transaction(scope, fn ->
        Person
        |> Query.scoped(scope)
        |> order_by([m], asc: m.inserted_at, asc: m.id)
        |> preload(:user)
        |> @@APP_MODULE@@.Repo.all()
      end)

    people
  end

  # Everyone in the workspace with users loaded, as `{by_membership_id, by_user_id}`.
  defp read_reporting(scope) do
    {:ok, members} =
      Tenant.transaction(scope, fn ->
        Person |> Query.scoped(scope) |> preload(:user) |> @@APP_MODULE@@.Repo.all()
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

  defp cast_id(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> {:ok, id}
      :error -> {:error, :not_found}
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
      Person |> Query.scoped(scope) |> where([m], m.user_id == ^id) |> @@APP_MODULE@@.Repo.one()
    end
  end

  defp not_own_manager(%{id: id}, %{id: id}), do: {:error, :self_manager}
  defp not_own_manager(_member, _manager), do: :ok

  # Refuses a manager who already reports, at any depth, to the member.
  defp no_loop(scope, member, manager) do
    managers =
      Person
      |> Query.scoped(scope)
      |> select([m], {m.id, m.manager_membership_id})
      |> @@APP_MODULE@@.Repo.all()
      |> Map.new()

    if reaches?(managers, manager.id, member.id), do: {:error, :cycle}, else: :ok
  end

  defp reaches?(_managers, nil, _target), do: false
  defp reaches?(_managers, target, target), do: true
  defp reaches?(managers, id, target), do: reaches?(managers, Map.get(managers, id), target)
end
