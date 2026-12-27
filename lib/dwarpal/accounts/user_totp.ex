defmodule Dwarpal.Accounts.UserTotp do
  @moduledoc """
  One row per user holding their two-factor (TOTP) secret and recovery codes
  (ID-12). The secret is AES-GCM ciphertext (`Dwarpal.Crypto`); recovery codes
  are stored only as Argon2 hashes. `confirmed_at` is `nil` while enrollment is
  pending and set once the user has proved a first code. See `Dwarpal.TwoFactor`.
  """
  use Ecto.Schema

  alias Dwarpal.Accounts.User

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "dwarpal_user_totps" do
    field :secret, :binary
    field :recovery_hashes, {:array, :string}, default: []
    field :confirmed_at, :utc_datetime
    # The period of the last code accepted, so it cannot be used again.
    field :last_step, :integer
    field :failed_attempts, :integer, default: 0
    field :locked_until, :utc_datetime
    belongs_to :user, User, type: :binary_id

    timestamps(type: :utc_datetime)
  end
end
