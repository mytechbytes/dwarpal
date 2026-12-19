defmodule @@APP_MODULE@@.Departments.Role do
  @moduledoc """
  A role inside one department, such as "Project Manager" or "QA".
  `max_members` caps how many people may hold it (empty means no limit).
  Roles are archived, never deleted. See `@@APP_MODULE@@.Departments.Roles`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias @@APP_MODULE@@.Departments.Department
  alias Dwarpal.Workspaces.Workspace

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_department_roles" do
    field :name, :string
    field :max_members, :integer
    field :archived_at, :utc_datetime
    # How many people hold the role. Filled in by `@@APP_MODULE@@.Departments.Roles.list/3`.
    field :holders, :integer, virtual: true

    belongs_to :workspace, Workspace, type: :binary_id
    belongs_to :department, Department, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc "True when the role has been archived."
  @spec archived?(t()) :: boolean()
  def archived?(%__MODULE__{archived_at: archived_at}), do: archived_at != nil

  @doc false
  def changeset(role, attrs) do
    role
    |> cast(attrs, [:name, :max_members])
    |> update_change(:name, &trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 120)
    |> validate_number(:max_members, greater_than: 0)
    |> unique_constraint(:name, name: :dwarpal_department_roles_department_id_name_index)
    |> check_constraint(:max_members, name: :dwarpal_department_roles_max_members_positive)
  end

  defp trim(value) when is_binary(value), do: String.trim(value)
  defp trim(value), do: value
end
