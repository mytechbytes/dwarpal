defmodule Dwarpal.Invitations.Invitation do
  @moduledoc """
  An invitation to join a workspace, sent to an email address with the roles
  the person will get.

  Only a hash of the emailed token is stored. An invitation is open until it is
  accepted, revoked or expires; `status/1` says which.
  """
  use Ecto.Schema

  alias Dwarpal.Accounts.User
  alias Dwarpal.Workspaces.Workspace

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}
  @type status :: :pending | :expired | :accepted | :revoked

  schema "dwarpal_invitations" do
    field :email, :string
    field :roles, {:array, :string}, default: []
    field :token_hash, :binary
    field :expires_at, :utc_datetime
    field :accepted_at, :utc_datetime
    field :revoked_at, :utc_datetime

    belongs_to :workspace, Workspace, type: :binary_id
    belongs_to :invited_by, User, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc "Where the invitation stands now."
  @spec status(t(), DateTime.t()) :: status()
  def status(%__MODULE__{} = invitation, now \\ DateTime.utc_now()) do
    cond do
      invitation.accepted_at -> :accepted
      invitation.revoked_at -> :revoked
      DateTime.compare(invitation.expires_at, now) != :gt -> :expired
      true -> :pending
    end
  end

  @doc "A new emailed token and the hash to store for it."
  @spec build_token() :: {String.t(), binary()}
  def build_token do
    raw = :crypto.strong_rand_bytes(32)
    {Base.url_encode64(raw, padding: false), hash(raw)}
  end

  @doc "The stored hash for a token from a link, or `:error` if it is not a valid token."
  @spec hash_token(term()) :: {:ok, binary()} | :error
  def hash_token(token) when is_binary(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, raw} when byte_size(raw) == 32 -> {:ok, hash(raw)}
      _ -> :error
    end
  end

  def hash_token(_), do: :error

  defp hash(raw), do: :crypto.hash(:sha256, raw)
end
