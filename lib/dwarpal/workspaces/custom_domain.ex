defmodule Dwarpal.Workspaces.CustomDomain do
  @moduledoc """
  A hostname a workspace has claimed for request routing (WS-06): a request
  arriving on `host` resolves to this workspace. It routes nothing until
  `verified_at` is set, proved with a DNS TXT record. Distinct from
  `Dwarpal.Workspaces.Domain` (IN-04), which matches *email* domains for
  join-by-domain.
  """
  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_custom_domains" do
    field :host, :string
    field :verification_token, :string
    field :verified_at, :utc_datetime
    field :live_at, :utc_datetime

    belongs_to :workspace, Dwarpal.Workspaces.Workspace, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(custom_domain, attrs) do
    custom_domain
    |> cast(attrs, [:host, :verification_token])
    |> validate_required([:host, :verification_token])
    |> unique_constraint([:workspace_id, :host],
      name: :dwarpal_custom_domains_workspace_id_host_index
    )
  end

  @doc "Whether the host is verified and so routes to its workspace."
  def verified?(%__MODULE__{verified_at: nil}), do: false
  def verified?(%__MODULE__{}), do: true
end
