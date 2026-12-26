defmodule Dwarpal.Notifications.Notification do
  @moduledoc "One notification of one person."
  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "dwarpal_notifications" do
    field :workspace_id, :binary_id
    field :kind, :string
    field :title, :string
    field :body, :string
    field :path, :string
    field :data, :map, default: %{}
    field :read_at, :utc_datetime
    belongs_to :user, Dwarpal.Accounts.User, type: :binary_id

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
