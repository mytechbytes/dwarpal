defmodule HostApp.Repo.Migrations.CreateInvoices do
  use Ecto.Migration

  def change do
    create table(:invoices, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :number, :string, null: false
      add :customer, :string, null: false
      add :amount_cents, :integer, null: false

      timestamps(type: :utc_datetime)
    end

    # An invoice number only has to be unique inside one workspace.
    Dwarpal.Migration.tenant_unique_index(:invoices, [:number])

    # The database itself hides other workspaces' rows.
    Dwarpal.Migration.enable_rls(:invoices)
  end
end
