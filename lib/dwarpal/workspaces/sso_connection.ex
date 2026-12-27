defmodule Dwarpal.Workspaces.SsoConnection do
  @moduledoc """
  A workspace's enterprise SSO connection (ID-14): an OIDC identity provider
  that signs its people in. The client secret is held encrypted
  (`Dwarpal.Crypto`); `client_secret/1` decrypts it for use.

  `enabled` turns the connection on for sign-in; `enforced` additionally refuses
  password, magic-link and social sign-in for the workspace's verified email
  domains, so SSO is the only way in.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Dwarpal.Workspaces.Workspace

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_workspace_sso" do
    field :discovery_url, :string
    field :client_id, :string
    field :client_secret, :binary, redact: true
    field :enabled, :boolean, default: false
    field :enforced, :boolean, default: false
    field :trust_two_factor, :boolean, default: true

    belongs_to :workspace, Workspace, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for a connection's plain fields. The encrypted `client_secret` is
  set by `Dwarpal.Sso`, which also enforces that an enabled connection has one.
  """
  def changeset(connection, attrs) do
    connection
    |> cast(attrs, [:discovery_url, :client_id, :enabled, :enforced, :trust_two_factor])
    |> validate_required([:discovery_url, :client_id])
    |> validate_format(:discovery_url, ~r{^https://}, message: "must be an https URL")
    |> validate_change(:discovery_url, fn :discovery_url, url ->
      if Dwarpal.Sso.HTTPAdapter.acceptable?(url),
        do: [],
        else: [discovery_url: "must be a public address"]
    end)
    |> validate_length(:discovery_url, max: 2000)
    |> validate_length(:client_id, max: 500)
  end

  @doc "The decrypted client secret, or `nil` if it cannot be read."
  @spec client_secret(t()) :: String.t() | nil
  def client_secret(%__MODULE__{client_secret: nil}), do: nil

  def client_secret(%__MODULE__{client_secret: ciphertext}) do
    case Dwarpal.Crypto.decrypt(ciphertext) do
      {:ok, secret} -> secret
      :error -> nil
    end
  end
end
