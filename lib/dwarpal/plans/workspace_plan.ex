defmodule Dwarpal.Plans.WorkspacePlan do
  @moduledoc """
  A workspace's plan limits (AP-03), written by the host's billing. `seats` and
  `apps` are nullable: `nil` means unlimited and, for `apps`, all apps allowed.
  `quotas` is a host-defined map of counters (Dwarpal stores them; the host
  enforces them). A workspace with no row uses the configured default.
  """
  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_workspace_plans" do
    field :name, :string
    field :seats, :integer
    field :apps, {:array, :string}
    field :quotas, :map, default: %{}
    field :status, :string, default: "active"
    field :trial_ends_at, :utc_datetime
    field :paid_until, :utc_datetime
    field :notice_days, :integer
    field :notice_for, :utc_datetime

    belongs_to :workspace, Dwarpal.Workspaces.Workspace, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(plan, attrs) do
    plan
    |> cast(attrs, [:name, :seats, :apps, :quotas])
    |> validate_number(:seats, greater_than_or_equal_to: 0)
  end
end
