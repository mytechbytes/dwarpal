defmodule @@APP_MODULE@@.Departments.DepartmentSchemasTest do
  use @@APP_MODULE@@.DataCase, async: true

  alias @@APP_MODULE@@.Departments.{Department, Role}

  describe "Department.changeset/2" do
    test "needs a name" do
      assert %{name: ["can't be blank"]} = errors_on(Department.changeset(%Department{}, %{}))
    end

    test "trims the name and turns a blank code into none" do
      changeset = Department.changeset(%Department{}, %{name: "  Engineering ", code: "   "})

      assert changeset.valid?
      assert get_change(changeset, :name) == "Engineering"
      refute Map.has_key?(changeset.changes, :code)
    end

    test "keeps a code, trimmed" do
      changeset = Department.changeset(%Department{}, %{name: "Engineering", code: " ENG "})
      assert get_change(changeset, :code) == "ENG"
    end

    test "limits the length of the name and code" do
      changeset =
        Department.changeset(%Department{}, %{
          name: String.duplicate("a", 121),
          code: String.duplicate("b", 33)
        })

      assert %{name: [_], code: [_]} = errors_on(changeset)
    end

    test "does not take the workspace or archive state from attributes" do
      changeset =
        Department.changeset(%Department{}, %{
          name: "Engineering",
          workspace_id: Ecto.UUID.generate(),
          archived_at: DateTime.utc_now()
        })

      refute Map.has_key?(changeset.changes, :workspace_id)
      refute Map.has_key?(changeset.changes, :archived_at)
    end

    test "archived?/1 follows archived_at" do
      refute Department.archived?(%Department{})
      assert Department.archived?(%Department{archived_at: ~U[2026-12-19 10:00:00Z]})
    end
  end

  describe "Role.changeset/2" do
    test "needs a name, and the limit is optional" do
      assert %{name: ["can't be blank"]} = errors_on(Role.changeset(%Role{}, %{}))
      assert Role.changeset(%Role{}, %{name: "QA"}).valid?
    end

    test "the limit must be above zero" do
      assert %{max_members: [_]} =
               errors_on(Role.changeset(%Role{}, %{name: "QA", max_members: 0}))

      assert %{max_members: [_]} =
               errors_on(Role.changeset(%Role{}, %{name: "QA", max_members: -1}))

      assert Role.changeset(%Role{}, %{name: "QA", max_members: 1}).valid?
    end

    test "does not take the department or archive state from attributes" do
      changeset =
        Role.changeset(%Role{}, %{
          name: "QA",
          department_id: Ecto.UUID.generate(),
          archived_at: DateTime.utc_now()
        })

      refute Map.has_key?(changeset.changes, :department_id)
      refute Map.has_key?(changeset.changes, :archived_at)
    end
  end
end
