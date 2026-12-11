defmodule Dwarpal.Accounts.Identity do
  @moduledoc """
  A way a user signs in other than a password: a Google or Microsoft account.

  An identity is matched on `provider` and `provider_uid` (the provider's
  stable subject id), never on email. `email_verified` records whether the
  provider's email claim is trusted; Dwarpal trusts Google's but not
  Microsoft's, because Microsoft lets an account owner set an unverified email.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Dwarpal.Accounts.User

  @providers ~w(google microsoft)

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_identities" do
    field :provider, :string
    field :provider_uid, :string
    field :email, :string
    field :email_verified, :boolean, default: false
    belongs_to :user, User, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc "The provider names an identity can have."
  def providers, do: @providers

  def changeset(identity, attrs) do
    identity
    |> cast(attrs, [:provider, :provider_uid, :email, :email_verified])
    |> validate_required([:provider, :provider_uid])
    |> validate_inclusion(:provider, @providers)
    |> validate_length(:provider_uid, max: 255)
    |> validate_length(:email, max: 320)
    |> unique_constraint([:provider, :provider_uid],
      name: :dwarpal_identities_provider_provider_uid_index,
      message: "is already linked to an account"
    )
    |> unique_constraint(:provider,
      name: :dwarpal_identities_user_id_provider_index,
      message: "is already linked to this account"
    )
  end
end
