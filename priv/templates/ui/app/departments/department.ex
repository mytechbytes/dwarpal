defmodule @@APP_MODULE@@.Departments.Department do
  @moduledoc """
  One department of a workspace. Departments form a tree: a department has at
  most one parent, and `archived_at` is set once it is archived (departments
  are never deleted). See `@@APP_MODULE@@.Departments`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Dwarpal.Workspaces.Workspace

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_departments" do
    field :name, :string
    field :code, :string
    field :archived_at, :utc_datetime
    # Workspace roles everyone in it, and below it, holds. See
    # `@@APP_MODULE@@.Departments.set_roles/3`.
    field :granted_roles, {:array, :string}, default: []

    belongs_to :workspace, Workspace, type: :binary_id
    belongs_to :parent, __MODULE__, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc "True when the department has been archived."
  @spec archived?(t()) :: boolean()
  def archived?(%__MODULE__{archived_at: archived_at}), do: archived_at != nil

  @doc false
  def changeset(department, attrs) do
    department
    |> cast(attrs, [:name, :code, :parent_id])
    |> update_change(:name, &trim/1)
    |> update_change(:code, &blank_to_nil/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 120)
    |> validate_length(:code, max: 32)
    |> unique_constraint(:name, name: :dwarpal_departments_sibling_name_index)
    |> unique_constraint(:name, name: :dwarpal_departments_root_name_index)
    |> unique_constraint(:code, name: :dwarpal_departments_code_index)
    |> foreign_key_constraint(:parent_id, name: :dwarpal_departments_parent_fkey)
  end

  defp trim(value) when is_binary(value), do: String.trim(value)
  defp trim(value), do: value

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(value), do: value
end
