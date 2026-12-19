defmodule Dwarpal.Workspaces.Membership do
  @moduledoc """
  Links a user to a workspace with one or more roles.

  `roles` holds role names defined in `config :dwarpal, :roles`. A user's
  effective permissions are the union of their roles' permissions.
  """
  use Ecto.Schema

  alias Dwarpal.Accounts.User
  alias Dwarpal.Workspaces.Workspace

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_memberships" do
    field :roles, {:array, :string}, default: []
    belongs_to :workspace, Workspace, type: :binary_id
    belongs_to :user, User, type: :binary_id

    timestamps(type: :utc_datetime)
  end
end
