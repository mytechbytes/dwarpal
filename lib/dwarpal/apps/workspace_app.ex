defmodule Dwarpal.Apps.WorkspaceApp do
  @moduledoc """
  A workspace's choice to switch an app on or off. A workspace with no row for
  an app uses the app's `default` from config.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_workspace_apps" do
    field :app, :string
    field :enabled, :boolean

    belongs_to :workspace, Dwarpal.Workspaces.Workspace, type: :binary_id
    belongs_to :updated_by, Dwarpal.Accounts.User, type: :binary_id

    timestamps(type: :utc_datetime)
  end
end
