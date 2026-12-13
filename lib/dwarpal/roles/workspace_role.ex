defmodule Dwarpal.Roles.WorkspaceRole do
  @moduledoc """
  One custom role a workspace defined for itself (RP-08). It grants the listed
  permissions, in addition to the global config roles. See `Dwarpal.Roles`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Dwarpal.Workspaces.Workspace

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_workspace_roles" do
    field :name, :string
    field :permissions, {:array, :string}, default: []

    belongs_to :workspace, Workspace, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @name_format ~r/^[a-z][a-z0-9_]*$/

  @doc false
  def changeset(role, attrs) do
    role
    |> cast(attrs, [:name, :permissions])
    |> update_change(:name, &normalize_name/1)
    |> validate_required([:name])
    |> validate_format(:name, @name_format,
      message: "must be lowercase letters, digits and underscores, starting with a letter"
    )
    |> validate_length(:name, max: 64)
    |> unique_constraint(:name, name: :dwarpal_workspace_roles_workspace_id_name_index)
  end

  defp normalize_name(name) when is_binary(name), do: name |> String.trim() |> String.downcase()
  defp normalize_name(name), do: name
end
