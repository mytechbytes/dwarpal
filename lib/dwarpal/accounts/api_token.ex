defmodule Dwarpal.Accounts.ApiToken do
  @moduledoc """
  A stored API token: either a refresh token (AT-02) or a personal access token
  (TK-01). Only the SHA-256 hash of the raw value is kept, so the table holds
  nothing reversible. Signed access tokens are stateless and have no row here.
  See `Dwarpal.ApiTokens`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Dwarpal.Accounts.User

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "dwarpal_api_tokens" do
    field :kind, :string
    field :hashed_token, :binary
    field :name, :string
    field :scopes, {:array, :string}, default: []
    field :expires_at, :utc_datetime
    field :last_used_at, :utc_datetime
    # A refresh token's sign-in, and when it was exchanged.
    field :family_id, :binary_id
    field :used_at, :utc_datetime

    belongs_to :user, User

    timestamps(type: :utc_datetime)
  end

  @kinds ~w(refresh personal)

  @doc false
  def changeset(token, attrs) do
    token
    |> cast(attrs, [:kind, :hashed_token, :name, :scopes, :expires_at, :last_used_at])
    |> validate_required([:kind, :hashed_token, :expires_at])
    |> validate_inclusion(:kind, @kinds)
  end
end
