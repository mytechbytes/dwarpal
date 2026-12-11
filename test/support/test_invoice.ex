defmodule Dwarpal.TestInvoice do
  @moduledoc false
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "test_invoices" do
    field :number, :string
    field :workspace_id, :binary_id
    timestamps()
  end
end

defmodule Dwarpal.TestMigrations.CreateInvoices do
  @moduledoc false
  use Ecto.Migration

  def up do
    create table(:test_invoices, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :number, :string, null: false
      timestamps()
    end

    Dwarpal.Migration.tenant_unique_index(:test_invoices, [:number])
    Dwarpal.Migration.enable_rls(:test_invoices)
  end

  def down do
    Dwarpal.Migration.disable_rls(:test_invoices)
    drop table(:test_invoices)
  end
end
