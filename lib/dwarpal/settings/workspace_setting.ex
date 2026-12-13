defmodule Dwarpal.Settings.WorkspaceSetting do
  @moduledoc """
  One per-workspace override of a runtime setting (CF-10). A row exists only
  for a key a workspace has set its own value for; without one the workspace
  reads the global value. See `Dwarpal.Settings`.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_workspace_settings" do
    field :key, :string
    # Wrapped as `%{"v" => value}` so a scalar stores in the jsonb column,
    # exactly like the global settings store.
    field :value, :map

    belongs_to :workspace, Dwarpal.Workspaces.Workspace, type: :binary_id

    timestamps(type: :utc_datetime)
  end
end
