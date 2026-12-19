defmodule @@APP_MODULE@@.Departments.DepartmentTablesTest do
  # The database rules behind departments, tested with plain SQL: composite
  # keys that stop a link across workspaces, uniqueness, the single primary
  # department and the manager link.
  use @@APP_MODULE@@.DataCase, async: true

  import Dwarpal.TestHelpers

  setup do
    owner_a = confirmed_user_fixture()
    owner_b = confirmed_user_fixture()
    a = workspace_fixture(owner_a)
    b = workspace_fixture(owner_b)

    %{a: a.id, b: b.id, owner_a: owner_a, owner_b: owner_b}
  end

  defp sql(query, params \\ []), do: @@APP_MODULE@@.Repo.query!(query, params)

  defp uuid(value), do: Ecto.UUID.dump!(value)

  defp department(workspace_id, name, parent_id \\ nil, code \\ nil) do
    %{rows: [[id]]} =
      sql(
        """
        INSERT INTO dwarpal_departments (id, workspace_id, parent_id, name, code, inserted_at, updated_at)
        VALUES (gen_random_uuid(), $1, $2, $3, $4, now(), now()) RETURNING id
        """,
        [uuid(workspace_id), parent_id, name, code]
      )

    id
  end

  defp role(workspace_id, department_id, name, max \\ nil) do
    %{rows: [[id]]} =
      sql(
        """
        INSERT INTO dwarpal_department_roles
          (id, workspace_id, department_id, name, max_members, inserted_at, updated_at)
        VALUES (gen_random_uuid(), $1, $2, $3, $4, now(), now()) RETURNING id
        """,
        [uuid(workspace_id), department_id, name, max]
      )

    id
  end

  defp membership_id(workspace_id, user) do
    %{rows: [[id]]} =
      sql("SELECT id FROM dwarpal_memberships WHERE workspace_id = $1 AND user_id = $2", [
        uuid(workspace_id),
        uuid(user.id)
      ])

    id
  end

  defp member(workspace_id, department_id, role_id, membership_id, primary? \\ false) do
    sql(
      """
      INSERT INTO dwarpal_department_memberships
        (id, workspace_id, department_id, department_role_id, membership_id, is_primary,
         inserted_at, updated_at)
      VALUES (gen_random_uuid(), $1, $2, $3, $4, $5, now(), now())
      """,
      [uuid(workspace_id), department_id, role_id, membership_id, primary?]
    )
  end

  # A violated constraint aborts the transaction, so each attempt runs in its
  # own savepoint and the test carries on.
  defp refused(fun) do
    result =
      try do
        @@APP_MODULE@@.Repo.transaction(fn -> fun.() end)
      rescue
        e in Postgrex.Error -> {:error, e}
      end

    assert {:error, %Postgrex.Error{postgres: %{code: code, constraint: constraint}}} = result
    {code, constraint}
  end

  test "row-level security is on for every department table" do
    %{rows: rows} =
      sql("""
      SELECT c.relname, c.relrowsecurity,
             EXISTS (SELECT 1 FROM pg_policies p WHERE p.tablename = c.relname)
      FROM pg_class c
      WHERE c.relname IN ('dwarpal_departments', 'dwarpal_department_roles',
                          'dwarpal_department_memberships')
      ORDER BY c.relname
      """)

    assert [
             ["dwarpal_department_memberships", true, true],
             ["dwarpal_department_roles", true, true],
             ["dwarpal_departments", true, true]
           ] = rows
  end

  describe "departments" do
    test "a parent in the same workspace is accepted", %{a: a} do
      parent = department(a, "Engineering")
      assert department(a, "Platform", parent)
    end

    test "a parent in another workspace is refused", %{a: a, b: b} do
      foreign = department(b, "Engineering")

      assert {:foreign_key_violation, "dwarpal_departments_parent_fkey"} =
               refused(fn -> department(a, "Platform", foreign) end)
    end

    test "a department cannot be its own parent", %{a: a} do
      id = department(a, "Engineering")

      assert {:check_violation, "dwarpal_departments_not_own_parent"} =
               refused(fn ->
                 sql("UPDATE dwarpal_departments SET parent_id = id WHERE id = $1", [id])
               end)
    end

    test "a parent that still has children cannot be deleted", %{a: a} do
      parent = department(a, "Engineering")
      department(a, "Platform", parent)

      assert {:foreign_key_violation, "dwarpal_departments_parent_fkey"} =
               refused(fn -> sql("DELETE FROM dwarpal_departments WHERE id = $1", [parent]) end)
    end

    test "sibling names are unique, ignoring case, but may repeat under another parent", %{a: a} do
      one = department(a, "One")
      two = department(a, "Two")
      department(a, "Platform", one)

      assert {:unique_violation, "dwarpal_departments_sibling_name_index"} =
               refused(fn -> department(a, "platform", one) end)

      assert department(a, "Platform", two)
    end

    test "top-level names are unique, and the same name is fine in another workspace",
         %{a: a, b: b} do
      department(a, "Engineering")

      assert {:unique_violation, "dwarpal_departments_root_name_index"} =
               refused(fn -> department(a, "ENGINEERING") end)

      assert department(b, "Engineering")
    end

    test "a code is unique in a workspace, and many departments may have none", %{a: a, b: b} do
      department(a, "One", nil, "ENG")
      department(a, "Two")
      department(a, "Three")

      assert {:unique_violation, "dwarpal_departments_code_index"} =
               refused(fn -> department(a, "Four", nil, "eng") end)

      assert department(b, "Four", nil, "ENG")
    end

    test "deleting a workspace removes its whole tree", %{a: a} do
      parent = department(a, "Engineering")
      department(a, "Platform", parent)

      sql("DELETE FROM dwarpal_workspaces WHERE id = $1", [uuid(a)])

      assert %{rows: [[0]]} =
               sql("SELECT count(*) FROM dwarpal_departments WHERE workspace_id = $1", [uuid(a)])
    end
  end

  describe "department roles" do
    test "a role needs a department of the same workspace", %{a: a, b: b} do
      foreign = department(b, "Engineering")

      assert {:foreign_key_violation, "dwarpal_department_roles_department_fkey"} =
               refused(fn -> role(a, foreign, "QA") end)
    end

    test "names are unique per department, ignoring case", %{a: a} do
      one = department(a, "One")
      two = department(a, "Two")
      role(a, one, "QA")

      assert {:unique_violation, _} = refused(fn -> role(a, one, "qa") end)
      assert role(a, two, "QA")
    end

    test "the limit must be above zero, or empty", %{a: a} do
      dept = department(a, "One")

      assert {:check_violation, "dwarpal_department_roles_max_members_positive"} =
               refused(fn -> role(a, dept, "QA", 0) end)

      assert role(a, dept, "Lead", 1)
      assert role(a, dept, "Dev", nil)
    end
  end

  describe "department memberships" do
    setup %{a: a, b: b, owner_a: owner_a, owner_b: owner_b} do
      dept = department(a, "Engineering")

      %{dept: dept, qa: role(a, dept, "QA", 10), person: membership_id(a, owner_a)}
      |> Map.put(:foreign_person, membership_id(b, owner_b))
    end

    test "adds a member", %{a: a, dept: dept, qa: qa, person: person} do
      member(a, dept, qa, person, true)

      assert %{rows: [[1]]} = sql("SELECT count(*) FROM dwarpal_department_memberships")
    end

    test "a person is in a department once", %{a: a, dept: dept, qa: qa, person: person} do
      member(a, dept, qa, person)

      assert {:unique_violation, _} = refused(fn -> member(a, dept, qa, person) end)
    end

    test "a person has at most one primary department", %{
      a: a,
      dept: dept,
      qa: qa,
      person: person
    } do
      other = department(a, "Support")
      support_qa = role(a, other, "QA")
      member(a, dept, qa, person, true)

      assert {:unique_violation, "dwarpal_department_memberships_primary_index"} =
               refused(fn -> member(a, other, support_qa, person, true) end)

      assert member(a, other, support_qa, person, false)
    end

    test "a role from another department is refused", %{a: a, dept: dept, person: person} do
      other = department(a, "Support")
      support_qa = role(a, other, "QA")

      assert {:foreign_key_violation, "dwarpal_department_memberships_role_fkey"} =
               refused(fn -> member(a, dept, support_qa, person) end)
    end

    test "a person from another workspace is refused",
         %{a: a, dept: dept, qa: qa, foreign_person: foreign_person} do
      assert {:foreign_key_violation, "dwarpal_department_memberships_membership_fkey"} =
               refused(fn -> member(a, dept, qa, foreign_person) end)
    end

    test "a department or role in use cannot be deleted", %{
      a: a,
      dept: dept,
      qa: qa,
      person: person
    } do
      member(a, dept, qa, person)

      assert {:foreign_key_violation, _} =
               refused(fn -> sql("DELETE FROM dwarpal_department_roles WHERE id = $1", [qa]) end)

      assert {:foreign_key_violation, _} =
               refused(fn -> sql("DELETE FROM dwarpal_departments WHERE id = $1", [dept]) end)
    end

    test "removing the person from the workspace removes them from every department",
         %{a: a, dept: dept, qa: qa, person: person} do
      member(a, dept, qa, person)
      sql("DELETE FROM dwarpal_memberships WHERE id = $1", [person])

      assert %{rows: [[0]]} = sql("SELECT count(*) FROM dwarpal_department_memberships")
    end
  end

  describe "manager" do
    setup %{a: a, b: b, owner_a: owner_a, owner_b: owner_b} do
      boss = confirmed_user_fixture()
      membership_fixture(%{id: a}, boss)

      %{
        owner: membership_id(a, owner_a),
        boss: membership_id(a, boss),
        foreign: membership_id(b, owner_b)
      }
    end

    defp set_manager(workspace_id, id, manager_id) do
      sql(
        "UPDATE dwarpal_memberships SET manager_membership_id = $2 WHERE id = $1 AND workspace_id = $3",
        [id, manager_id, uuid(workspace_id)]
      )
    end

    test "a manager in the same workspace is accepted", %{a: a, owner: owner, boss: boss} do
      set_manager(a, owner, boss)

      assert %{rows: [[^boss]]} =
               sql("SELECT manager_membership_id FROM dwarpal_memberships WHERE id = $1", [owner])
    end

    test "a manager in another workspace is refused", %{a: a, owner: owner, foreign: foreign} do
      assert {:foreign_key_violation, "dwarpal_memberships_manager_fkey"} =
               refused(fn -> set_manager(a, owner, foreign) end)
    end

    test "nobody manages themselves", %{a: a, owner: owner} do
      assert {:check_violation, "dwarpal_memberships_not_own_manager"} =
               refused(fn -> set_manager(a, owner, owner) end)
    end

    test "removing the manager clears only the link, never the workspace", %{
      a: a,
      owner: owner,
      boss: boss
    } do
      set_manager(a, owner, boss)
      sql("DELETE FROM dwarpal_memberships WHERE id = $1", [boss])

      assert %{rows: [[nil, workspace]]} =
               sql(
                 "SELECT manager_membership_id, workspace_id FROM dwarpal_memberships WHERE id = $1",
                 [owner]
               )

      assert workspace == uuid(a)
    end
  end
end
