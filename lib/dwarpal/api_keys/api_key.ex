defmodule Dwarpal.ApiKeys.ApiKey do
  @moduledoc "A workspace's API key. See `Dwarpal.ApiKeys`."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_api_keys" do
    field :workspace_id, :binary_id
    field :name, :string
    field :key_id, :string
    field :mode, :string
    field :secret_hash, :binary, redact: true
    field :secret_encrypted, :binary, redact: true
    field :secret_hint, :string
    field :scopes, {:array, :string}, default: []
    field :enabled, :boolean, default: true
    field :expires_at, :utc_datetime
    field :last_used_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end
end
