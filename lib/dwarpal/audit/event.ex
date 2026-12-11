defmodule Dwarpal.Audit.Event do
  @moduledoc "One row of the audit log. See `Dwarpal.Audit`."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_audit_events" do
    field :action, :string
    field :metadata, :map, default: %{}
    field :ip, :string

    belongs_to :workspace, Dwarpal.Workspaces.Workspace, type: :binary_id
    belongs_to :actor, Dwarpal.Accounts.User, type: :binary_id

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
