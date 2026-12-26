defmodule Dwarpal.Webhooks.Delivery do
  @moduledoc "One event for one endpoint, with what came of sending it."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_webhook_deliveries" do
    field :workspace_id, :binary_id
    field :endpoint_id, :binary_id
    field :event, :string
    field :payload, :map
    field :status, :string, default: "pending"
    field :attempts, :integer, default: 0
    field :response_status, :integer
    field :error, :string

    timestamps(type: :utc_datetime_usec)
  end
end
