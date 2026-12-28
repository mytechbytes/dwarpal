defmodule @@APP_MODULE@@.Departments.Grants do
  @moduledoc false
  # The workspace roles departments give. A department's `granted_roles` reach
  # everyone in it and below it. They are copied to each membership's
  # `inherited_roles`, so a permission check never walks the tree.
  alias Dwarpal.{Events, Query}

  defp repo, do: @@APP_MODULE@@.Repo

  # The roles a person gets by being in this department: its own and those of
  # every department above it. None through an archived one.
  def roles_of(scope, department_id) do
    case Ecto.UUID.cast(department_id) do
      {:ok, id} -> chain_roles(scope, id)
      :error -> []
    end
  end

  defp chain_roles(scope, id) do
    %{rows: rows} =
      repo().query!(
        """
        WITH RECURSIVE chain AS (
          SELECT parent_id, granted_roles FROM dwarpal_departments
           WHERE workspace_id = $1 AND id = $2
          UNION ALL
          SELECT d.parent_id, d.granted_roles FROM dwarpal_departments d
            JOIN chain c ON d.id = c.parent_id
           WHERE d.archived_at IS NULL
        )
        SELECT DISTINCT unnest(granted_roles) FROM chain
        """,
        [dump(Query.workspace_id!(scope)), dump(id)]
      )

    Enum.map(rows, &hd/1)
  end

  # Whether the actor may give or take away these roles by arranging people and
  # departments: the same reach as on the members screen.
  def allow(_scope, []), do: :ok
  def allow(scope, roles), do: Dwarpal.Members.check_grant(scope, roles)

  # Brings every membership of the workspace up to date. Runs in the caller's
  # transaction and returns the users whose roles changed.
  def recompute(scope) do
    %{rows: rows} =
      repo().query!(
        """
        WITH RECURSIVE chain AS (
          SELECT dm.membership_id, d.parent_id, d.granted_roles
            FROM dwarpal_department_memberships dm
            JOIN dwarpal_departments d ON d.id = dm.department_id
           WHERE dm.workspace_id = $1 AND d.archived_at IS NULL
          UNION
          SELECT c.membership_id, p.parent_id, p.granted_roles
            FROM chain c
            JOIN dwarpal_departments p ON p.id = c.parent_id
           WHERE p.archived_at IS NULL
        ), granted AS (
          SELECT membership_id, array_agg(DISTINCT role ORDER BY role) AS roles
            FROM chain, unnest(granted_roles) AS role
           GROUP BY membership_id
        ), wanted AS (
          SELECT m.id, COALESCE(g.roles, '{}')::varchar[] AS roles
            FROM dwarpal_memberships m
            LEFT JOIN granted g ON g.membership_id = m.id
           WHERE m.workspace_id = $1
        )
        UPDATE dwarpal_memberships m SET inherited_roles = w.roles
          FROM wanted w
         WHERE m.id = w.id AND m.inherited_roles::varchar[] <> w.roles
        RETURNING m.user_id
        """,
        [dump(Query.workspace_id!(scope))]
      )

    Enum.map(rows, fn [id] -> Ecto.UUID.load!(id) end)
  end

  # Open pages of those people pick up their new permissions.
  def announce(scope, user_ids) do
    workspace_id = Query.workspace_id!(scope)
    Enum.each(user_ids, &Events.membership_changed(workspace_id, &1, :roles))
  end

  defp dump(id), do: Ecto.UUID.dump!(id)
end
