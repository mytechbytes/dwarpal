defmodule @@APP_MODULE@@.Departments.Member do
  @moduledoc """
  A person's place in one department: which department, which of its roles,
  and whether it is their primary department. Links a workspace membership to
  a department. See `@@APP_MODULE@@.Departments.Members`.
  """
  use Ecto.Schema

  alias @@APP_MODULE@@.Departments.{Department, Role}
  alias Dwarpal.Workspaces.{Membership, Workspace}

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_department_memberships" do
    field :is_primary, :boolean, default: false

    belongs_to :workspace, Workspace, type: :binary_id
    belongs_to :department, Department, type: :binary_id
    belongs_to :role, Role, foreign_key: :department_role_id, type: :binary_id
    belongs_to :membership, Membership, type: :binary_id

    timestamps(type: :utc_datetime)
  end
end
