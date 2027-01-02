defmodule Dwarpal.DataTransferTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.TestHelpers

  alias Dwarpal.{DataImport, DataTransfer, ForbiddenError, Members, Permissions}
  alias Dwarpal.Audit.Event

  setup do
    Dwarpal.RateLimit.ETS.reset()
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Move Co", slug: "move-co"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp member(workspace, roles) do
    user = confirmed_user_fixture()
    membership_fixture(workspace, user, roles)
    workspace_scope(user, workspace)
  end

  defp run(scope, list, csv, opts \\ []),
    do: DataImport.run(scope, list, :csv, csv, [url_fun: &"http://x/#{&1}"] ++ opts)

  defp results({:ok, rows}),
    do:
      Enum.map(rows, fn
        %{line: line, result: {:ok, _}} -> {line, :ok}
        %{line: line, result: {:error, reason}} -> {line, reason}
      end)

  describe "permissions" do
    test "each list has its own, held by owners and admins by default", %{
      scope: owner,
      workspace: workspace
    } do
      admin = member(workspace, ["admin"])
      plain = member(workspace, ["member"])

      for list <- ~w(members invitations departments department_members roles) do
        assert DataTransfer.can_export?(owner, list)
        assert DataTransfer.can_import?(owner, list)
        refute DataTransfer.can_export?(plain, list)
        refute DataTransfer.can_import?(plain, list)
      end

      for list <- ~w(members invitations roles), do: assert(DataTransfer.can_import?(admin, list))
      # The default admin does not manage departments, so cannot add them either.
      refute DataTransfer.can_import?(admin, "departments")
      assert "members:export" in Permissions.catalog()
      refute DataTransfer.can_import?(owner, "audit")
    end

    test "never shows more than the screen does", %{workspace: workspace} do
      admin = member(workspace, ["admin"])
      # An admin holds audit:export, but not the audit:read the screen needs.
      refute DataTransfer.can_export?(admin, "audit")
      assert_raise ForbiddenError, fn -> Dwarpal.Audit.export_csv(admin) end
    end

    test "platform lists need a platform role", %{scope: owner} do
      refute DataTransfer.can_export?(owner, "platform_users")
      {:ok, user} = Dwarpal.Platform.grant(owner.user, "platform_admin")
      assert DataTransfer.can_export?(Dwarpal.Scope.for_user(user), "platform_users")

      {:ok, support} = Dwarpal.Platform.grant(confirmed_user_fixture(), "support")
      refute DataTransfer.can_export?(Dwarpal.Scope.for_user(support), "platform_users")
    end

    test "an import without the permission is refused", %{workspace: workspace} do
      plain = member(workspace, ["member"])

      assert_raise ForbiddenError, fn -> run(plain, "members", "email\na@b.com\n") end
    end
  end

  describe "import" do
    test "members: invites by email and adds people who do not sign in", %{scope: scope} do
      csv = """
      email,name,roles,sign_in
      new@example.com,,member,
      bad-address,,,
      ,Ravi Kumar,member,
      desk@example.com,Desk Person,member,no
      """

      assert results(run(scope, "members", csv)) ==
               [{2, :ok}, {3, :invalid_email}, {4, :ok}, {5, :ok}]

      names = Enum.map(Members.list(scope), & &1.user.name)
      assert "Ravi Kumar" in names and "Desk Person" in names

      # The same file again adds nobody twice.
      assert [_, _, {4, :already_exists}, {5, :already_exists}] =
               results(run(scope, "members", csv))

      assert [%{metadata: %{"list" => "members", "created" => 3}} | _] =
               TestRepo.all(from e in Event, where: e.action == "data.imported")
    end

    test "invitations: from Excel, with roles", %{scope: scope} do
      {:ok, xlsx} =
        Dwarpal.Tabular.write(:xlsx, "x", ["Email", "Roles"], [["c@example.com", "member;admin"]])

      assert {:ok, [%{result: {:ok, invitation}}]} =
               DataImport.run(scope, "invitations", :xlsx, xlsx, url_fun: &"http://x/#{&1}")

      assert invitation.roles == ["member", "admin"]
    end

    test "says what is wrong with the file itself", %{scope: scope} do
      assert {:error, {:missing_columns, ["email"]}} = run(scope, "invitations", "name\nx\n")
      assert {:error, :no_rows} = run(scope, "invitations", "email\n")
      assert {:error, :no_rows} = run(scope, "roles", "")
    end

    test "departments: a tree, parents first", %{scope: scope} do
      csv = """
      name,code,parent
      Sales,SAL,
      North,SAL-N,SAL
      Lost,,Nowhere
      """

      assert results(run(scope, "departments", csv)) ==
               [{2, :ok}, {3, :ok}, {4, :unknown_parent}]

      assert [%{department: %{name: "Sales"}, children: [%{department: %{name: "North"}}]}] =
               Dwarpal.Departments.tree(scope)

      assert results(run(scope, "departments", "name,code\nSales,SAL\n")) ==
               [{2, :already_exists}]
    end

    test "department members: by email and role name", %{scope: scope, workspace: workspace} do
      {:ok, department} = Dwarpal.Departments.create(scope, %{name: "Ops"})
      {:ok, _role} = Dwarpal.Departments.Roles.create(scope, department.id, %{name: "Lead"})
      person = member(workspace, ["member"]).user

      csv = """
      email,role,primary,department
      #{person.email},lead,yes,Ops
      #{person.email},lead,yes,
      stranger@example.com,lead,,
      #{person.email},boss,,
      #{person.email},lead,,Elsewhere
      """

      assert results(run(scope, "department_members", csv, department_id: department.id)) == [
               {2, :ok},
               {3, :already_member},
               {4, :not_a_member},
               {5, :unknown_role},
               {6, :other_department}
             ]
    end

    test "custom roles", %{scope: scope} do
      {:ok, _} = Dwarpal.Settings.put("custom_roles.enabled", true)

      csv = "name,permissions\nclerk,members:export; roles:export\nowner,\n"

      assert results(run(scope, "roles", csv)) == [{2, :ok}, {3, :reserved}]
      assert [%{permissions: permissions}] = Dwarpal.Roles.list(scope)
      assert Enum.sort(permissions) == ["members:export", "roles:export"]
    end
  end
end
