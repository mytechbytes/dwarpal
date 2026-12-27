defmodule Dwarpal.Accounts.Passkey do
  @moduledoc """
  One registered passkey (a WebAuthn credential) belonging to a user (ID-13).

  A passkey's private key never leaves the authenticator, so nothing secret is
  stored here: only the public `credential_id`, the public key (a COSE key,
  stored as an Erlang term), the signature counter (`sign_count`, checked for
  regression to catch a cloned authenticator) and a human `label`. A user may
  have several. See `Dwarpal.Passkeys`.
  """
  use Ecto.Schema

  import Ecto.Changeset

  alias Dwarpal.Accounts.User

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "dwarpal_user_passkeys" do
    field :credential_id, :binary
    field :public_key, :binary
    field :sign_count, :integer, default: 0
    field :label, :string
    field :aaguid, :binary
    field :last_used_at, :utc_datetime
    belongs_to :user, User, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(passkey, attrs) do
    passkey
    |> cast(attrs, [:credential_id, :public_key, :sign_count, :label, :aaguid])
    |> validate_required([:credential_id, :public_key, :label])
    |> validate_length(:label, max: 100)
    |> unique_constraint(:credential_id)
  end

  @doc "The COSE public key, decoded from storage."
  @spec cose_key(t()) :: map()
  def cose_key(%__MODULE__{public_key: bin}), do: :erlang.binary_to_term(bin, [:safe])

  @doc "Encodes a COSE public key for storage."
  @spec encode_cose_key(map()) :: binary()
  def encode_cose_key(cose_key), do: :erlang.term_to_binary(cose_key)
end
