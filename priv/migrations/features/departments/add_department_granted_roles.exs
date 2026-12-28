defmodule Dwarpal.Migrations.Features.Departments.AddDepartmentGrantedRoles do
  use Ecto.Migration

  # The workspace roles that everyone in a department, and below it, holds.
  def change do
    alter table(:dwarpal_departments) do
      add :granted_roles, {:array, :string}, null: false, default: []
    end
  end
end
