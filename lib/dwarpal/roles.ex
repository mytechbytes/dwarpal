defmodule Dwarpal.Roles do
  @moduledoc """
  Per-workspace custom roles (RP-08).

  A workspace can define its own roles — a name and a set of permissions — on
  top of the global config roles (`Dwarpal.Permissions`). Custom roles are
  **additive**: config roles stay the baseline, a custom name may not collide
  with a config role name, and a custom role may grant only permissions the
  person creating it already holds, never `:all`. So a custom role can never
  hand out more access than its author has.

  The feature is off until `config :dwarpal, custom_roles: [enabled: true]`, or
  the runtime setting `custom_roles.enabled` is set.
  Managing roles needs the `roles:manage` permission (the owner holds it through
  `:all`). Deleting a role in use strips it from the members who hold it — they
  keep their other roles — matching how a removed config role grants nothing.
  """
  import Ecto.Query, warn: false, except: [update: 3]

  alias Dwarpal.{Audit, Events, Permissions, Query, Scope, Tenant}
  alias Dwarpal.Roles.WorkspaceRole
  alias Dwarpal.Workspaces.Membership

  @type error :: :forbidden | :disabled | :reserved | :beyond_reach | :not_found

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc "True when per-workspace custom roles are turned on."
  @spec allow_custom?() :: boolean()
  def allow_custom?, do: Dwarpal.Settings.enabled?("custom_roles.enabled")

  @doc """
  A workspace's custom roles as `%{name => [permission]}`, for the permission
  resolver. Empty when the feature is off. Read in the system context, filtered
  to the one workspace, so it works inside or outside a tenant transaction.
  """
  @spec permission_table(Ecto.UUID.t()) :: %{String.t() => [String.t()]}
  def permission_table(workspace_id) when is_binary(workspace_id) do
    if allow_custom?() do
      Tenant.system(fn ->
        from(r in WorkspaceRole,
          where: r.workspace_id == ^workspace_id,
          select: {r.name, r.permissions}
        )
        |> repo().all()
        |> Map.new()
      end)
    else
      %{}
    end
  end

  @doc "A workspace's custom roles, newest first. Any member may list them."
  @spec list(Scope.t()) :: [WorkspaceRole.t()]
  def list(%Scope{} = scope) do
    {:ok, roles} =
      Tenant.transaction(scope, fn ->
        WorkspaceRole
        |> Query.scoped(scope)
        |> order_by([r], asc: r.name)
        |> repo().all()
      end)

    roles
  end

  @doc """
  The permissions a custom role in this scope may grant: the ones the acting
  user actually holds (so nobody hands out more than they have), each paired
  with the app that owns it, for a management screen. Sorted.
  """
  @spec grantable_permissions(Scope.t()) :: [String.t()]
  def grantable_permissions(%Scope{} = scope) do
    Permissions.catalog() |> Enum.filter(&Dwarpal.can?(scope, &1))
  end

  @doc """
  Creates a custom role. `attrs` carries `name` and `permissions` (a list of
  strings). Needs `roles:manage`; the name may not be a config role name; every
  permission must be one the acting user holds. Returns `{:ok, role}` or
  `{:error, reason | changeset}`.
  """
  @spec create(Scope.t(), map()) ::
          {:ok, WorkspaceRole.t()} | {:error, error() | Ecto.Changeset.t()}
  def create(%Scope{} = scope, attrs) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- require_enabled(),
         :ok <- require_manage(scope),
         {:ok, name} <- check_not_reserved(attrs),
         :ok <- check_within_reach(scope, attrs) do
      result =
        Tenant.transaction(scope, fn ->
          changeset = WorkspaceRole.changeset(%WorkspaceRole{workspace_id: workspace_id}, attrs)

          # Check the name in Elixir: a unique-constraint violation would abort
          # the whole transaction, not just return the changeset.
          if taken?(workspace_id, name) do
            {:error, Ecto.Changeset.add_error(changeset, :name, "has already been taken")}
          else
            repo().insert(changeset)
          end
        end)

      case result do
        {:ok, {:ok, role}} ->
          Events.roles_changed(workspace_id)

          Audit.log("role.created",
            workspace: workspace_id,
            actor: scope.user,
            metadata: %{name: name}
          )

          {:ok, role}

        {:ok, {:error, changeset}} ->
          {:error, changeset}
      end
    end
  end

  @doc """
  Updates a custom role's permissions (the name is fixed). Same permission as
  `create/2`, and the new permissions must still be within the acting user's
  reach, as must the ones the role holds now. Returns `{:ok, role}` or
  `{:error, reason | changeset}`.
  """
  @spec update(Scope.t(), Ecto.UUID.t(), map()) ::
          {:ok, WorkspaceRole.t()} | {:error, error() | Ecto.Changeset.t()}
  def update(%Scope{} = scope, id, attrs) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- require_enabled(),
         :ok <- require_manage(scope),
         :ok <- check_within_reach(scope, attrs) do
      result =
        Tenant.transaction(scope, fn ->
          case fetch(scope, id) do
            nil ->
              repo().rollback(:not_found)

            role ->
              require_reach_of(scope, role)

              # The name never changes here, so only permissions are cast.
              role
              |> WorkspaceRole.changeset(Map.put(normalize(attrs), "name", role.name))
              |> repo().update()
          end
        end)

      case result do
        {:ok, {:ok, role}} ->
          Events.roles_changed(workspace_id)

          Audit.log("role.updated",
            workspace: workspace_id,
            actor: scope.user,
            metadata: %{name: role.name}
          )

          {:ok, role}

        {:ok, {:error, changeset}} ->
          {:error, changeset}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  @doc """
  Deletes a custom role and strips it from every member who holds it (they keep
  their other roles). Needs `roles:manage` and every permission the role holds. Returns `{:ok, role}` or
  `{:error, reason}`.
  """
  @spec delete(Scope.t(), Ecto.UUID.t()) :: {:ok, WorkspaceRole.t()} | {:error, error()}
  def delete(%Scope{} = scope, id) do
    workspace_id = Query.workspace_id!(scope)

    with :ok <- require_enabled(),
         :ok <- require_manage(scope) do
      result =
        Tenant.transaction(scope, fn ->
          case fetch(scope, id) do
            nil ->
              repo().rollback(:not_found)

            role ->
              require_reach_of(scope, role)
              strip_from_members(workspace_id, role.name)
              repo().delete!(role)
          end
        end)

      case result do
        {:ok, role} ->
          Events.roles_changed(workspace_id)

          Audit.log("role.deleted",
            workspace: workspace_id,
            actor: scope.user,
            metadata: %{name: role.name}
          )

          {:ok, role}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  ## Helpers

  defp taken?(workspace_id, name) do
    repo().exists?(
      from r in WorkspaceRole, where: r.workspace_id == ^workspace_id and r.name == ^name
    )
  end

  defp fetch(scope, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> WorkspaceRole |> Query.scoped(scope) |> where([r], r.id == ^id) |> repo().one()
      :error -> nil
    end
  end

  # Remove the role name from every membership's `roles` array in this workspace.
  defp strip_from_members(workspace_id, name) do
    query =
      from(m in Membership,
        where: m.workspace_id == ^workspace_id and fragment("? = ANY(?)", ^name, m.roles)
      )

    query
    |> Ecto.Query.update([m], set: [roles: fragment("array_remove(?, ?)", m.roles, ^name)])
    |> repo().update_all([])

    strip_from_departments(workspace_id, name)
  end

  # A department that gave the role stops, and so does what people got from it.
  defp strip_from_departments(workspace_id, name) do
    if Dwarpal.Departments.enabled?() do
      for {table, column} <- [
            {"dwarpal_departments", "granted_roles"},
            {"dwarpal_memberships", "inherited_roles"}
          ] do
        repo().query!(
          "UPDATE #{table} SET #{column} = array_remove(#{column}, $2) WHERE workspace_id = $1",
          [Ecto.UUID.dump!(workspace_id), name]
        )
      end
    end
  end

  defp require_enabled do
    if allow_custom?(), do: :ok, else: {:error, :disabled}
  end

  defp require_manage(scope) do
    if Dwarpal.can?(scope, "roles:manage"), do: :ok, else: {:error, :forbidden}
  end

  defp check_not_reserved(attrs) do
    name =
      (attrs[:name] || attrs["name"] || "") |> to_string() |> String.trim() |> String.downcase()

    if name in Permissions.role_names(),
      do: {:error, :reserved},
      else: {:ok, name}
  end

  # Every permission must be one the acting user can actually exercise, so a
  # custom role never grants more than its author holds.
  defp check_within_reach(scope, attrs) do
    permissions = attrs[:permissions] || attrs["permissions"] || []

    if Enum.all?(permissions, &Dwarpal.can?(scope, &1)),
      do: :ok,
      else: {:error, :beyond_reach}
  end

  # Changing or removing a role changes what its members can do, so it takes
  # everything the role holds now. An app being switched off does not count.
  defp require_reach_of(scope, role) do
    if scope.permissions != :all and
         not Enum.all?(role.permissions, &MapSet.member?(scope.permissions, &1)),
       do: repo().rollback(:beyond_reach)
  end

  defp normalize(attrs) do
    Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
  end
end
