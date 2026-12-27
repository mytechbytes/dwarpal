defmodule Dwarpal.Workspaces.Domain do
  @moduledoc """
  A domain a workspace has claimed for join-by-domain (IN-04). It admits no one
  until `verified_at` is set (proved with a DNS TXT record) and `auto_join` is
  on. `join_role` is the role a domain joiner is given; `include_subdomains`
  lets `user@eu.example.com` match `example.com`.
  """
  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  schema "dwarpal_workspace_domains" do
    field :domain, :string
    field :verification_token, :string
    field :verified_at, :utc_datetime
    field :failing_since, :utc_datetime
    field :auto_join, :boolean, default: false
    field :join_role, :string, default: "member"
    field :include_subdomains, :boolean, default: false

    belongs_to :workspace, Dwarpal.Workspaces.Workspace, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def policy_changeset(domain, attrs) do
    domain
    |> cast(attrs, [:auto_join, :join_role, :include_subdomains])
    |> validate_required([:join_role])
  end

  @doc "Whether the domain is verified and so can admit anyone."
  def verified?(%__MODULE__{verified_at: nil}), do: false
  def verified?(%__MODULE__{}), do: true
end
