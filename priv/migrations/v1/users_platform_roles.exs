defmodule Dwarpal.Migrations.V1.UsersPlatformRoles do
  use Ecto.Migration

  # Named to run after the users table exists.
  def change do
    alter table(:dwarpal_users) do
      add :platform_roles, {:array, :string}, null: false, default: []
    end
  end
end
