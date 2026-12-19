defmodule @@APP_MODULE@@.Departments.Person do
  @moduledoc """
  A workspace member as the reporting lines see them: the membership row with
  its `manager_membership_id`. It reads the same table as
  `Dwarpal.Workspaces.Membership`, which does not know about managers.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "dwarpal_memberships" do
    field :workspace_id, :binary_id
    belongs_to :user, Dwarpal.Accounts.User
    belongs_to :manager, __MODULE__, foreign_key: :manager_membership_id
    field :roles, {:array, :string}, default: []

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}
end
