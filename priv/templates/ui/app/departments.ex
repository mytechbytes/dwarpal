defmodule @@APP_MODULE@@.Departments do
  @moduledoc """
  Departments inside a workspace.

  Switch them on, and run the migrations
  (`mix dwarpal.gen.migrations --departments`):

      nothing to switch on

  `mix dwarpal.gen.departments` copies this code into your app instead, for an
  app that needs to change it.

  Departments form a tree: each has at most one parent, and the tree is at most
  `max_depth` levels deep (a top-level department is level 1; set it with
  `config :@@APP@@, @@APP_MODULE@@.Departments, max_depth: 8`). A
  department is archived, never deleted: it keeps its history and its people,
  and takes no new ones. A department with active children cannot be archived.

  Reading is open to any member of the workspace. Changing needs the
  `departments:manage` permission (the owner holds it through `:all`).

  The roles in a department are in `@@APP_MODULE@@.Departments.Roles`, and who is in
  it in `@@APP_MODULE@@.Departments.Members`. Everything here is logged to
  `Dwarpal.Audit` once the change is saved.

  Changes that touch the shape of the tree take a lock for the workspace, so
  two people moving departments at the same moment cannot make a loop.
  """
  import Ecto.Query, warn: false

  alias Dwarpal.{Audit, Query, Scope, Tenant}
  alias @@APP_MODULE@@.Departments.{Department, Grants}

  @type error ::
          :forbidden
          | :not_found
          | :cycle
          | :too_deep
          | :archived
          | :has_children

  @type status :: :active | :archived | :all

  @type node_t :: %{department: Department.t(), children: [node_t()]}

  defp repo, do: @@APP_MODULE@@.Repo

  @doc "Whether this app uses departments (`config :dwarpal, departments:`)."
  @spec enabled?() :: boolean()
  def enabled?,
    do: :@@APP@@ |> Application.get_env(__MODULE__, []) |> Keyword.get(:enabled, true)

  @doc false
  # The department screens do not exist in an app that has not switched them on.
  def on_mount(:require_enabled, _params, _session, socket) do
    if enabled?(), do: {:cont, socket}, else: raise(Dwarpal.Workspaces.NotFoundError)
  end

  @doc "The most levels a department tree may have."
  @spec max_depth() :: pos_integer()
  def max_depth do
    :@@APP@@ |> Application.get_env(__MODULE__, []) |> Keyword.get(:max_depth, 8)
  end

  ## Reading

  @doc """
  A workspace's departments, sorted by name. Any member may list them.

  Options:

    * `:status` - `:active` (default), `:archived` or `:all`.
    * `:parent_id` - only the children of this department, or only the
      top-level ones when `nil`.
  """
  @spec list(Scope.t(), keyword()) :: [Department.t()]
  def list(%Scope{} = scope, opts \\ []) do
    query = Department |> Query.scoped(scope) |> by_status(opts[:status] || :active)

    query =
      if Keyword.has_key?(opts, :parent_id) do
        case opts[:parent_id] do
          nil -> where(query, [d], is_nil(d.parent_id))
          id -> where(query, [d], d.parent_id == ^id)
        end
      else
        query
      end

    read(scope, fn -> query |> order_by([d], asc: d.name) |> repo().all() end)
  end

  @doc """
  The departments as a tree: a list of `%{department: department, children:
  [...]}` nodes, top-level first, every level sorted by name. Takes `:status`
  like `list/2`. A department whose parent is left out by the status filter
  is shown at the top.
  """
  @spec tree(Scope.t(), keyword()) :: [node_t()]
  def tree(%Scope{} = scope, opts \\ []) do
    departments = list(scope, status: opts[:status] || :active)
    ids = MapSet.new(departments, & &1.id)
    by_parent = Enum.group_by(departments, &parent_key(&1, ids))

    build(by_parent, nil)
  end

  defp parent_key(%{parent_id: nil}, _ids), do: nil

  defp parent_key(%{parent_id: parent_id}, ids),
    do: if(MapSet.member?(ids, parent_id), do: parent_id, else: nil)

  defp build(by_parent, key) do
    by_parent
    |> Map.get(key, [])
    |> Enum.map(fn department ->
      %{department: department, children: build(by_parent, department.id)}
    end)
  end

  @doc "One department. `{:error, :not_found}` when it is not in the workspace."
  @spec get(Scope.t(), Ecto.UUID.t()) :: {:ok, Department.t()} | {:error, :not_found}
  def get(%Scope{} = scope, id) do
    case read(scope, fn -> fetch(scope, id) end) do
      nil -> {:error, :not_found}
      department -> {:ok, department}
    end
  end

  @doc "The direct children of a department, sorted by name. Takes `:status`."
  @spec children(Scope.t(), Ecto.UUID.t(), keyword()) :: [Department.t()]
  def children(%Scope{} = scope, id, opts \\ []) do
    case cast_id(id) do
      nil -> []
      id -> list(scope, Keyword.put(opts, :parent_id, id))
    end
  end

  @doc """
  The departments above this one, from the top-level one down to its parent.
  Empty for a top-level department or one that is not in the workspace.
  """
  @spec ancestors(Scope.t(), Ecto.UUID.t()) :: [Department.t()]
  def ancestors(%Scope{} = scope, id) do
    with id when is_binary(id) <- cast_id(id) do
      read(scope, fn ->
        by_id = scope |> all_departments() |> Map.new(&{&1.id, &1})
        chain(by_id, by_id[id])
      end)
    else
      _ -> []
    end
  end

  defp chain(_by_id, nil), do: []

  defp chain(by_id, %{parent_id: parent_id}) do
    case by_id[parent_id] do
      nil -> []
      parent -> chain(by_id, parent) ++ [parent]
    end
  end

  @doc """
  Every department below this one, at any depth, sorted by name. Takes
  `:status`.
  """
  @spec descendants(Scope.t(), Ecto.UUID.t(), keyword()) :: [Department.t()]
  def descendants(%Scope{} = scope, id, opts \\ []) do
    with id when is_binary(id) <- cast_id(id) do
      read(scope, fn ->
        all = all_departments(scope)
        below = descendant_ids(edges(all), id)

        all
        |> Enum.filter(&MapSet.member?(below, &1.id))
        |> Enum.filter(&status_matches?(&1, opts[:status] || :active))
        |> Enum.sort_by(& &1.name)
      end)
    else
      _ -> []
    end
  end

  ## Changing

  @doc """
  Creates a department. `attrs` carries `name`, and optionally `code` and
  `parent_id`. Needs `departments:manage`.

  Returns `{:ok, department}`, or `{:error, reason | changeset}`: `:not_found`
  for a parent that is not in the workspace, `:archived` for an archived
  parent, `:too_deep` when the tree would pass `max_depth`.
  """
  @spec create(Scope.t(), map()) ::
          {:ok, Department.t()} | {:error, error() | Ecto.Changeset.t()}
  def create(%Scope{} = scope, attrs) do
    workspace_id = Query.workspace_id!(scope)
    attrs = normalize(attrs)

    with :ok <- require_manage(scope) do
      result =
        transact(scope, fn ->
          lock_tree(workspace_id)
          parent_id = blank_to_nil(attrs["parent_id"])

          with {:ok, parent} <- fetch_parent(scope, parent_id),
               :ok <- check_depth_for_new(scope, parent) do
            %Department{workspace_id: workspace_id}
            |> Department.changeset(attrs)
            |> check_taken(workspace_id, parent_id, nil)
            |> insert()
          end
        end)

      audited(result, "department.created", scope)
    end
  end

  @doc """
  Changes a department's `name` and `code`. Needs `departments:manage`. An
  archived department can be renamed. Use `move/3` to change the parent.
  """
  @spec update(Scope.t(), Ecto.UUID.t(), map()) ::
          {:ok, Department.t()} | {:error, error() | Ecto.Changeset.t()}
  def update(%Scope{} = scope, id, attrs) do
    workspace_id = Query.workspace_id!(scope)
    attrs = attrs |> normalize() |> Map.take(["name", "code"])

    with :ok <- require_manage(scope) do
      result =
        transact(scope, fn ->
          case fetch(scope, id) do
            nil ->
              {:error, :not_found}

            department ->
              changeset =
                department
                |> Department.changeset(attrs)
                |> check_taken(workspace_id, department.parent_id, department.id)

              case insert_or_update(changeset) do
                {:ok, updated} -> {:ok, {updated, department.name}}
                error -> error
              end
          end
        end)

      case result do
        {:ok, {department, was}} ->
          log("department.updated", scope, department, %{previous_name: was})
          {:ok, department}

        error ->
          error
      end
    end
  end

  @doc """
  Moves a department under another one, or to the top level when
  `new_parent_id` is `nil`. Its own departments move with it. Needs
  `departments:manage`.

  Returns `{:ok, department}`, or `{:error, reason | changeset}`: `:cycle`
  when the new parent is the department itself or one of its descendants,
  `:too_deep` when the tree would pass `max_depth`, `:archived` for an
  archived parent, `:not_found` for an unknown one.
  """
  @spec move(Scope.t(), Ecto.UUID.t(), Ecto.UUID.t() | nil) ::
          {:ok, Department.t()} | {:error, error() | Ecto.Changeset.t()}
  def move(%Scope{} = scope, id, new_parent_id) do
    workspace_id = Query.workspace_id!(scope)
    new_parent_id = blank_to_nil(new_parent_id)

    with :ok <- require_manage(scope) do
      result =
        transact(scope, fn ->
          lock_tree(workspace_id)

          with %Department{} = department <- fetch(scope, id) || {:error, :not_found},
               {:ok, parent} <- fetch_parent(scope, new_parent_id),
               :ok <- check_no_cycle(scope, department, new_parent_id),
               :ok <- check_depth_for_move(scope, department, parent),
               :ok <- allow_move(scope, department, new_parent_id) do
            if department.parent_id == new_parent_id do
              {:ok, {department, department.parent_id, []}}
            else
              changeset =
                department
                |> Ecto.Changeset.change(parent_id: new_parent_id)
                |> check_taken(workspace_id, new_parent_id, department.id)

              case insert_or_update(changeset) do
                {:ok, moved} -> {:ok, {moved, department.parent_id, Grants.recompute(scope)}}
                error -> error
              end
            end
          end
        end)

      case result do
        {:ok, {department, was, changed}} ->
          Grants.announce(scope, changed)

          if was != department.parent_id do
            log("department.moved", scope, department, %{from: was, to: department.parent_id})
          end

          {:ok, department}

        error ->
          error
      end
    end
  end

  @doc """
  Archives a department: it keeps its people and history and takes no new
  ones. Needs `departments:manage`. Returns `{:error, :has_children}` while it
  still has active child departments. Archiving an archived one changes
  nothing.
  """
  @spec archive(Scope.t(), Ecto.UUID.t()) :: {:ok, Department.t()} | {:error, error()}
  def archive(%Scope{} = scope, id) do
    with :ok <- require_manage(scope) do
      scope
      |> transact(fn ->
        lock_tree(Query.workspace_id!(scope))

        with %Department{} = department <- fetch(scope, id) || {:error, :not_found} do
          cond do
            Department.archived?(department) ->
              {:ok, {department, false, []}}

            active_children?(scope, department) ->
              {:error, :has_children}

            true ->
              with :ok <- Grants.allow(scope, Grants.roles_of(scope, department.id)) do
                {:ok, updated} = set_archived(department, DateTime.utc_now(:second))
                {:ok, {updated, true, Grants.recompute(scope)}}
              end
          end
        end
      end)
      |> finish_archive("department.archived", scope)
    end
  end

  @doc """
  Brings an archived department back. Needs `departments:manage`. Returns
  `{:error, :archived}` while its parent is still archived. Restoring an active
  one changes nothing.
  """
  @spec restore(Scope.t(), Ecto.UUID.t()) :: {:ok, Department.t()} | {:error, error()}
  def restore(%Scope{} = scope, id) do
    with :ok <- require_manage(scope) do
      scope
      |> transact(fn ->
        lock_tree(Query.workspace_id!(scope))

        with %Department{} = department <- fetch(scope, id) || {:error, :not_found},
             {:ok, _parent} <- fetch_parent(scope, department.parent_id) do
          if Department.archived?(department) do
            with :ok <- Grants.allow(scope, Grants.roles_of(scope, department.id)) do
              {:ok, updated} = set_archived(department, nil)
              {:ok, {updated, true, Grants.recompute(scope)}}
            end
          else
            {:ok, {department, false, []}}
          end
        end
      end)
      |> finish_archive("department.restored", scope)
    end
  end

  defp finish_archive({:ok, {department, changed?, user_ids}}, action, scope) do
    Grants.announce(scope, user_ids)
    if changed?, do: log(action, scope, department)
    {:ok, department}
  end

  defp finish_archive({:error, reason}, _action, _scope), do: {:error, reason}

  @doc """
  Links a department to workspace roles. Everyone in it, and in the departments
  under it, holds them while they belong; `[]` removes the link. `"owner"`
  cannot be linked.

  Needs `departments:manage` and `members:manage`, and the roles, old and new,
  must be within the acting user's reach. The same reach is asked of anyone who
  adds or removes people, or moves, archives or restores a department that
  gives roles.
  """
  @spec set_roles(Scope.t(), Ecto.UUID.t(), [String.t()]) ::
          {:ok, Department.t()} | {:error, error() | :unknown_role}
  def set_roles(%Scope{} = scope, id, roles) when is_list(roles) do
    roles = roles |> Enum.uniq() |> Enum.sort()

    with :ok <- require_manage(scope),
         :ok <- Dwarpal.Members.check_permission(scope, "members:manage"),
         :ok <- grantable(scope, roles) do
      result =
        transact(scope, fn ->
          lock_tree(Query.workspace_id!(scope))

          with %Department{} = department <- fetch(scope, id) || {:error, :not_found},
               :ok <- Grants.allow(scope, Enum.uniq(department.granted_roles ++ roles)) do
            updated =
              department |> Ecto.Changeset.change(granted_roles: roles) |> repo().update!()

            {:ok, {updated, department.granted_roles, Grants.recompute(scope)}}
          end
        end)

      with {:ok, {department, was, changed}} <- result do
        Grants.announce(scope, changed)

        if was != department.granted_roles,
          do: log("department.roles_linked", scope, department, %{from: was, to: roles})

        {:ok, department}
      end
    end
  end

  defp grantable(_scope, []), do: :ok

  defp grantable(scope, roles) do
    cond do
      "owner" in roles -> {:error, :forbidden}
      match?({:ok, _}, Dwarpal.Members.validate_roles(scope, roles)) -> :ok
      true -> {:error, :unknown_role}
    end
  end

  ## Shared by the department modules

  # Moving changes which roles flow down, so both sides must be within reach.
  defp allow_move(_scope, %Department{parent_id: parent_id}, parent_id), do: :ok

  defp allow_move(scope, department, new_parent_id) do
    roles = Grants.roles_of(scope, department.id) ++ Grants.roles_of(scope, new_parent_id)
    Grants.allow(scope, Enum.uniq(roles))
  end

  @doc false
  def require_manage(scope) do
    if Dwarpal.can?(scope, "departments:manage"), do: :ok, else: {:error, :forbidden}
  end

  @doc false
  def normalize(attrs), do: Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

  @doc false
  def cast_id(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  @doc false
  def blank_to_nil(value) when value in [nil, ""], do: nil
  def blank_to_nil(value), do: value

  # Runs `fun` in the workspace's transaction. `fun` returns `{:ok, value}` or
  # `{:error, reason}`; an error rolls the transaction back and is returned.
  @doc false
  @spec transact(Scope.t(), (-> {:ok, term()} | {:error, term()})) ::
          {:ok, term()} | {:error, term()}
  def transact(scope, fun) do
    Tenant.transaction(scope, fn ->
      case fun.() do
        {:ok, value} -> value
        {:error, reason} -> repo().rollback(reason)
      end
    end)
  end

  # Serialises changes to the shape of one workspace's tree (and reporting
  # lines) until the transaction ends.
  @doc false
  def lock_tree(workspace_id, kind \\ "departments") do
    repo().query!("SELECT pg_advisory_xact_lock(hashtext($1))", [
      "dwarpal:#{kind}:#{workspace_id}"
    ])

    :ok
  end

  @doc false
  def fetch(scope, id) do
    case cast_id(id) do
      nil -> nil
      id -> Department |> Query.scoped(scope) |> where([d], d.id == ^id) |> repo().one()
    end
  end

  @doc false
  def log(action, scope, department, extra \\ %{}) do
    Audit.log(action,
      workspace: Query.workspace_id!(scope),
      actor: scope.user,
      metadata: Map.merge(department_metadata(department), extra)
    )
  end

  ## Helpers

  defp read(scope, fun) do
    {:ok, result} = Tenant.transaction(scope, fun)
    result
  end

  defp all_departments(scope), do: Department |> Query.scoped(scope) |> repo().all()

  defp edges(departments), do: Map.new(departments, &{&1.id, &1.parent_id})

  defp by_status(query, :all), do: query
  defp by_status(query, :active), do: where(query, [d], is_nil(d.archived_at))
  defp by_status(query, :archived), do: where(query, [d], not is_nil(d.archived_at))

  defp status_matches?(_department, :all), do: true
  defp status_matches?(department, :active), do: not Department.archived?(department)
  defp status_matches?(department, :archived), do: Department.archived?(department)

  # The ids of every department below `id`.
  defp descendant_ids(edges, id) do
    children = Enum.group_by(edges, fn {_id, parent_id} -> parent_id end, fn {id, _} -> id end)
    collect(children, [id], MapSet.new())
  end

  defp collect(_children, [], acc), do: acc

  defp collect(children, [id | rest], acc) do
    below = Map.get(children, id, [])
    collect(children, below ++ rest, Enum.reduce(below, acc, &MapSet.put(&2, &1)))
  end

  # How many levels the tree has from `id` down, counting `id` itself.
  defp height(edges, id) do
    children = Enum.group_by(edges, fn {_id, parent_id} -> parent_id end, fn {id, _} -> id end)
    levels(children, id)
  end

  defp levels(children, id) do
    case Map.get(children, id, []) do
      [] -> 1
      below -> 1 + (below |> Enum.map(&levels(children, &1)) |> Enum.max())
    end
  end

  # The level of a department: 1 for a top-level one.
  defp depth(edges, id), do: depth(edges, id, 1)
  defp depth(_edges, nil, acc), do: acc - 1
  defp depth(edges, id, acc), do: depth(edges, Map.get(edges, id), acc + 1)

  defp fetch_parent(_scope, nil), do: {:ok, nil}

  defp fetch_parent(scope, parent_id) do
    case fetch(scope, parent_id) do
      nil -> {:error, :not_found}
      parent -> if Department.archived?(parent), do: {:error, :archived}, else: {:ok, parent}
    end
  end

  defp check_depth_for_new(_scope, nil), do: :ok

  defp check_depth_for_new(scope, parent) do
    edges = scope |> all_departments() |> edges()
    if depth(edges, parent.id) + 1 > max_depth(), do: {:error, :too_deep}, else: :ok
  end

  defp check_no_cycle(_scope, _department, nil), do: :ok

  defp check_no_cycle(scope, department, new_parent_id) do
    below = scope |> all_departments() |> edges() |> descendant_ids(department.id)

    if new_parent_id == department.id or MapSet.member?(below, new_parent_id),
      do: {:error, :cycle},
      else: :ok
  end

  defp check_depth_for_move(scope, department, parent) do
    edges = scope |> all_departments() |> edges()
    base = if parent, do: depth(edges, parent.id), else: 0

    if base + height(edges, department.id) > max_depth(), do: {:error, :too_deep}, else: :ok
  end

  defp active_children?(scope, department) do
    Department
    |> Query.scoped(scope)
    |> where([d], d.parent_id == ^department.id and is_nil(d.archived_at))
    |> repo().exists?()
  end

  defp set_archived(department, value) do
    department |> Ecto.Changeset.change(archived_at: value) |> repo().update()
  end

  # A unique-constraint violation would abort the whole transaction, so names
  # and codes are checked first and turned into changeset errors.
  defp check_taken(changeset, workspace_id, parent_id, own_id) do
    changeset
    |> add_taken(:name, workspace_id, parent_id, own_id)
    |> add_taken(:code, workspace_id, nil, own_id)
  end

  defp add_taken(changeset, field, workspace_id, parent_id, own_id) do
    value = Ecto.Changeset.get_field(changeset, field)

    if is_binary(value) and value != "" and
         taken?(field, value, workspace_id, parent_id, own_id) do
      Ecto.Changeset.add_error(changeset, field, "has already been taken")
    else
      changeset
    end
  end

  defp taken?(field, value, workspace_id, parent_id, own_id) do
    query =
      from(d in Department,
        where: d.workspace_id == ^workspace_id,
        where: fragment("lower(?) = lower(?)", field(d, ^field), ^value)
      )

    query =
      cond do
        field == :code -> query
        is_nil(parent_id) -> where(query, [d], is_nil(d.parent_id))
        true -> where(query, [d], d.parent_id == ^parent_id)
      end

    query = if own_id, do: where(query, [d], d.id != ^own_id), else: query
    repo().exists?(query)
  end

  defp insert(%Ecto.Changeset{valid?: false} = changeset), do: {:error, changeset}
  defp insert(changeset), do: repo().insert(changeset)

  defp insert_or_update(%Ecto.Changeset{valid?: false} = changeset), do: {:error, changeset}
  defp insert_or_update(changeset), do: repo().update(changeset)

  defp audited({:ok, department}, action, scope) do
    log(action, scope, department)
    {:ok, department}
  end

  defp audited(error, _action, _scope), do: error

  defp department_metadata(department),
    do: %{id: department.id, name: department.name}
end
