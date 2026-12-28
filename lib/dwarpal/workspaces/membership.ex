defmodule Dwarpal.Workspaces.Membership do
  @moduledoc """
  Links a user to a workspace with one or more roles.

  `roles` holds role names defined in `config :dwarpal, :roles`.
  `inherited_roles` holds those their departments give them. A user's effective
  permissions are the union of both, or, with `role_switching: true`, those of
  the one role they are acting in (`active_role`). A membership with
  `login_disabled_at` set gives no access.
  """
  use Ecto.Schema

  alias Dwarpal.Accounts.User
  alias Dwarpal.Workspaces.Workspace

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_memberships" do
    field :roles, {:array, :string}, default: []
    field :inherited_roles, {:array, :string}, default: []
    field :active_role, :string
    field :login_disabled_at, :utc_datetime
    belongs_to :workspace, Workspace, type: :binary_id
    belongs_to :user, User, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc "Every role the member holds: their own and their departments'."
  @spec all_roles(%{required(:roles) => [String.t()], optional(any()) => any()}) :: [String.t()]
  def all_roles(%{roles: roles} = membership),
    do: Enum.uniq(roles ++ Map.get(membership, :inherited_roles, []))
end
