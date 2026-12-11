defmodule HostApp.Invoices do
  @moduledoc """
  The invoices app, as an example of a workspace-owned table: every function
  takes the scope, filters by its workspace and runs inside
  `Dwarpal.Tenant.transaction/2`, so the database enforces it too.
  """

  import Ecto.Query

  alias Dwarpal.{Query, Tenant}
  alias HostApp.Invoices.Invoice
  alias HostApp.Repo

  def list_invoices(scope) do
    Dwarpal.authorize!(scope, "invoice:read")

    {:ok, invoices} =
      Tenant.transaction(scope, fn ->
        Invoice
        |> Query.scoped(scope)
        |> order_by([i], desc: i.inserted_at, desc: i.id)
        |> Repo.all()
      end)

    invoices
  end

  def change_invoice(attrs \\ %{}), do: Invoice.changeset(%Invoice{}, attrs)

  def create_invoice(scope, attrs) do
    Dwarpal.authorize!(scope, "invoice:create")
    workspace_id = Query.workspace_id!(scope)

    {:ok, result} =
      Tenant.transaction(scope, fn ->
        %Invoice{workspace_id: workspace_id}
        |> Invoice.changeset(attrs)
        # A savepoint, so a duplicate number comes back as a form error
        # instead of aborting the transaction.
        |> Repo.insert(mode: :savepoint)
      end)

    result
  end
end
