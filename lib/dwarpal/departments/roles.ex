defmodule Dwarpal.Departments.Roles do
  @moduledoc """
  The roles inside one department, such as "Project Manager" (one person) or
  "QA" (up to ten).

  `max_members` caps how many people may hold a role; leave it empty for no
  limit. The cap is checked when someone is added (`Dwarpal.Departments.Members`)
  and when it is lowered here: it cannot go below the number of people who hold
  the role now (`{:error, :over_capacity}`).

  Roles are archived, never deleted. An archived role stays with the people who
  hold it and cannot be given to anyone new. Same access and switch as
  `Dwarpal.Departments`: reading is open to members, changing needs
  `departments:manage`, and changes are logged to `Dwarpal.Audit`.
  """
  import Ecto.Query, warn: false

  alias Dwarpal.{Audit, Departments, Query, Scope}
  alias Dwarpal.Departments.{Department, Member, Role}

  @type error :: Departments.error() | :over_capacity

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc """
  The roles of a department, sorted by name, each with `holders` filled in.
  Takes `:status` (`:active` by default, `:archived` or `:all`). Empty for a
  department that is not in the workspace.
  """
  @spec list(Scope.t(), Ecto.UUID.t(), keyword()) :: [Role.t()]
  def list(%Scope{} = scope, department_id, opts \\ []) do
    case Departments.cast_id(department_id) do
      nil ->
        []

      department_id ->
        status = opts[:status] || :active

        {:ok, roles} =
          Dwarpal.Tenant.transaction(scope, fn ->
            Role
            |> Query.scoped(scope)
            |> where([r], r.department_id == ^department_id)
            |> by_status(status)
            |> join(:left, [r], m in Member, on: m.department_role_id == r.id)
            |> group_by([r], r.id)
            |> select([r, m], %{r | holders: count(m.id)})
            |> order_by([r], asc: r.name)
            |> repo().all()
          end)

        roles
    end
  end

  @doc "One role. `{:error, :not_found}` when it is not in the workspace."
  @spec get(Scope.t(), Ecto.UUID.t()) :: {:ok, Role.t()} | {:error, :not_found}
  def get(%Scope{} = scope, id) do
    {:ok, role} = Dwarpal.Tenant.transaction(scope, fn -> fetch(scope, id) end)
    if role, do: {:ok, role}, else: {:error, :not_found}
  end

  @doc """
  Creates a role in a department. `attrs` carries `name` and an optional
  `max_members`. Needs `departments:manage`. Returns `{:error, :archived}` for an
  archived department and `{:error, :not_found}` for an unknown one.
  """
  @spec create(Scope.t(), Ecto.UUID.t(), map()) ::
          {:ok, Role.t()} | {:error, error() | Ecto.Changeset.t()}
  def create(%Scope{} = scope, department_id, attrs) do
    workspace_id = Query.workspace_id!(scope)
    attrs = Departments.normalize(attrs)

    with :ok <- Departments.require_enabled(),
         :ok <- Departments.require_manage(scope) do
      result =
        Departments.transact(scope, fn ->
          with %Department{} = department <-
                 Departments.fetch(scope, department_id) || {:error, :not_found},
               :ok <- active(department) do
            %Role{workspace_id: workspace_id, department_id: department.id}
            |> Role.changeset(attrs)
            |> check_taken(department.id, nil)
            |> insert()
          end
        end)

      with {:ok, role} <- result do
        log("department_role.created", scope, role)
        {:ok, role}
      end
    end
  end

  @doc """
  Changes a role's `name` and `max_members`. Needs `departments:manage`. The
  limit cannot go below the number of people who hold the role
  (`{:error, :over_capacity}`).
  """
  @spec update(Scope.t(), Ecto.UUID.t(), map()) ::
          {:ok, Role.t()} | {:error, error() | Ecto.Changeset.t()}
  def update(%Scope{} = scope, id, attrs) do
    attrs = attrs |> Departments.normalize() |> Map.take(["name", "max_members"])

    with :ok <- Departments.require_enabled(),
         :ok <- Departments.require_manage(scope) do
      result =
        Departments.transact(scope, fn ->
          with %Role{} = role <- fetch_locked(scope, id) || {:error, :not_found} do
            changeset =
              role
              |> Role.changeset(attrs)
              |> check_taken(role.department_id, role.id)

            with :ok <- check_capacity(changeset, role) do
              insert_or_update(changeset)
            end
          end
        end)

      with {:ok, role} <- result do
        log("department_role.updated", scope, role)
        {:ok, role}
      end
    end
  end

  @doc """
  Archives a role: the people who hold it keep it, and it cannot be given to
  anyone new. Needs `departments:manage`. Archiving an archived role changes
  nothing.
  """
  @spec archive(Scope.t(), Ecto.UUID.t()) :: {:ok, Role.t()} | {:error, error()}
  def archive(%Scope{} = scope, id), do: set_archived(scope, id, :archive)

  @doc """
  Brings an archived role back. Needs `departments:manage`. Returns
  `{:error, :archived}` while its department is archived.
  """
  @spec restore(Scope.t(), Ecto.UUID.t()) :: {:ok, Role.t()} | {:error, error()}
  def restore(%Scope{} = scope, id), do: set_archived(scope, id, :restore)

  defp set_archived(scope, id, direction) do
    with :ok <- Departments.require_enabled(),
         :ok <- Departments.require_manage(scope) do
      result =
        Departments.transact(scope, fn ->
          with %Role{} = role <- fetch_locked(scope, id) || {:error, :not_found},
               :ok <- department_ok(scope, role, direction) do
            case {direction, Role.archived?(role)} do
              {:archive, false} -> change_archived(role, DateTime.utc_now(:second))
              {:restore, true} -> change_archived(role, nil)
              _ -> {:ok, {role, false}}
            end
          end
        end)

      case result do
        {:ok, {role, changed?}} ->
          if changed?, do: log("department_role.#{past(direction)}", scope, role)
          {:ok, role}

        error ->
          error
      end
    end
  end

  defp past(:archive), do: "archived"
  defp past(:restore), do: "restored"

  defp department_ok(scope, role, :restore) do
    case Departments.fetch(scope, role.department_id) do
      nil -> {:error, :not_found}
      department -> active(department)
    end
  end

  defp department_ok(_scope, _role, :archive), do: :ok

  defp change_archived(role, value) do
    {:ok, updated} = role |> Ecto.Changeset.change(archived_at: value) |> repo().update()
    {:ok, {updated, true}}
  end

  ## Shared with the members module

  @doc false
  def fetch(scope, id) do
    case Departments.cast_id(id) do
      nil -> nil
      id -> Role |> Query.scoped(scope) |> where([r], r.id == ^id) |> repo().one()
    end
  end

  # Reads the role and holds its row until the transaction ends, so the count of
  # holders cannot change under the caller (the cap, `max_members`, is checked
  # against it).
  @doc false
  def fetch_locked(scope, id) do
    case Departments.cast_id(id) do
      nil ->
        nil

      id ->
        Role
        |> Query.scoped(scope)
        |> where([r], r.id == ^id)
        |> lock("FOR UPDATE")
        |> repo().one()
    end
  end

  @doc false
  def holders(role_id) do
    repo().aggregate(from(m in Member, where: m.department_role_id == ^role_id), :count)
  end

  ## Helpers

  defp active(%Department{} = department),
    do: if(Department.archived?(department), do: {:error, :archived}, else: :ok)

  defp by_status(query, :all), do: query
  defp by_status(query, :active), do: where(query, [r], is_nil(r.archived_at))
  defp by_status(query, :archived), do: where(query, [r], not is_nil(r.archived_at))

  # Checked in Elixir: a unique-constraint violation would abort the whole
  # transaction, not just return the changeset.
  defp check_taken(changeset, department_id, own_id) do
    name = Ecto.Changeset.get_field(changeset, :name)

    taken? =
      is_binary(name) and name != "" and
        repo().exists?(
          from r in Role,
            where: r.department_id == ^department_id,
            where: fragment("lower(?) = lower(?)", r.name, ^name),
            where: ^if(own_id, do: dynamic([r], r.id != ^own_id), else: true)
        )

    if taken?,
      do: Ecto.Changeset.add_error(changeset, :name, "has already been taken"),
      else: changeset
  end

  defp check_capacity(changeset, role) do
    case Ecto.Changeset.fetch_change(changeset, :max_members) do
      {:ok, max} when is_integer(max) ->
        if holders(role.id) > max, do: {:error, :over_capacity}, else: :ok

      _ ->
        :ok
    end
  end

  defp insert(%Ecto.Changeset{valid?: false} = changeset), do: {:error, changeset}
  defp insert(changeset), do: repo().insert(changeset)

  defp insert_or_update(%Ecto.Changeset{valid?: false} = changeset), do: {:error, changeset}
  defp insert_or_update(changeset), do: repo().update(changeset)

  defp log(action, scope, role) do
    Audit.log(action,
      workspace: Query.workspace_id!(scope),
      actor: scope.user,
      metadata: %{
        id: role.id,
        name: role.name,
        department_id: role.department_id,
        max_members: role.max_members
      }
    )
  end
end
