defmodule Dwarpal.ServiceToken do
  @moduledoc """
  A stored service token for server-to-server calls (TK-02). It identifies a
  service, not a user, so it has a `name` and no owner. Only the SHA-256 hash of
  the raw value is kept, so the table holds nothing reversible. `expires_at` may
  be `nil`, for a non-expiring credential. See `Dwarpal.ServiceTokens`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "dwarpal_service_tokens" do
    field :name, :string
    field :hashed_token, :binary
    field :scopes, {:array, :string}, default: []
    field :expires_at, :utc_datetime
    field :last_used_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(token, attrs) do
    token
    |> cast(attrs, [:name, :hashed_token, :scopes, :expires_at, :last_used_at])
    |> validate_required([:name, :hashed_token])
    |> validate_length(:name, min: 1, max: 160)
  end
end
