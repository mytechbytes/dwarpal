defmodule Dwarpal.Files.File do
  @moduledoc """
  A file stored for a workspace. The bytes live in the storage adapter; this
  row holds what is known about them.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  schema "dwarpal_files" do
    field :workspace_id, :binary_id
    field :uploaded_by_id, :binary_id
    field :name, :string
    field :content_type, :string
    field :size, :integer
    field :checksum, :string
    field :storage_key, :string

    timestamps()
  end
end
