defmodule Dwarpal.Workspaces.SlugRedirect do
  @moduledoc "A former slug of a workspace. It redirects to the workspace's current slug."
  use Ecto.Schema

  alias Dwarpal.Workspaces.Workspace

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "dwarpal_workspace_slug_redirects" do
    field :slug, :string
    belongs_to :workspace, Workspace, type: :binary_id

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
