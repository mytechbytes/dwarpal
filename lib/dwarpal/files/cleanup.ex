defmodule Dwarpal.Files.Cleanup do
  @moduledoc false
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @timestamps_opts [type: :utc_datetime]

  schema "dwarpal_file_cleanups" do
    field :workspace_id, :binary_id
    field :storage_key, :string
    field :attempts, :integer, default: 0
    field :last_error, :string

    timestamps()
  end
end
