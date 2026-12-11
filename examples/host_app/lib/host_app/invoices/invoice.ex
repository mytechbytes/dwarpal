defmodule HostApp.Invoices.Invoice do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "invoices" do
    field :number, :string
    field :customer, :string
    field :amount_cents, :integer

    belongs_to :workspace, Dwarpal.Workspaces.Workspace, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  def changeset(invoice, attrs) do
    invoice
    |> cast(attrs, [:number, :customer, :amount_cents])
    |> validate_required([:number, :customer, :amount_cents])
    |> validate_length(:number, max: 40)
    |> validate_length(:customer, max: 120)
    |> validate_number(:amount_cents, greater_than: 0)
    |> unique_constraint(:number, name: :invoices_workspace_id_number_index)
  end
end
