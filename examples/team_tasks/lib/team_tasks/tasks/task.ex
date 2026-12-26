defmodule TeamTasks.Tasks.Task do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "tasks" do
    field :title, :string
    field :done, :boolean, default: false
    belongs_to :workspace, Dwarpal.Workspaces.Workspace, type: :binary_id

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(task, attrs) do
    task
    |> cast(attrs, [:title])
    |> validate_required([:title])
    |> validate_length(:title, max: 200)
  end
end
