defmodule Dwarpal.Webhooks.Endpoint do
  @moduledoc "A workspace's webhook receiver. See `Dwarpal.Webhooks`."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_webhook_endpoints" do
    field :workspace_id, :binary_id
    field :url, :string
    field :events, {:array, :string}, default: []
    field :secret, :binary, redact: true
    field :previous_secret, :binary, redact: true
    field :previous_secret_until, :utc_datetime
    field :enabled, :boolean, default: true
    field :failures, :integer, default: 0

    timestamps(type: :utc_datetime)
  end
end
