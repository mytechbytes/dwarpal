defmodule Notes.Notebook.Note do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "notes" do
    field :body, :string
    belongs_to :workspace, Dwarpal.Workspaces.Workspace, type: :binary_id

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(note, attrs) do
    note
    |> cast(attrs, [:body])
    |> validate_required([:body])
    |> validate_length(:body, max: 1000)
  end
end
