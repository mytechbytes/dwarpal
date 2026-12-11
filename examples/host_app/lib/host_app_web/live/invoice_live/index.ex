defmodule HostAppWeb.InvoiceLive.Index do
  use HostAppWeb, :live_view

  alias HostApp.Invoices

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Invoices")}
        <:subtitle>{@current_scope.workspace.name}</:subtitle>
      </.header>

      <.can scope={@current_scope} permission="invoice:create">
        <.form for={@form} id="invoice_form" phx-submit="save" phx-change="validate" class="mb-8">
          <.input field={@form[:number]} label={gettext("Number")} required />
          <.input field={@form[:customer]} label={gettext("Customer")} required />
          <.input
            field={@form[:amount_cents]}
            type="number"
            label={gettext("Amount (cents)")}
            required
          />
          <.button phx-disable-with={gettext("Saving...")} class="btn btn-primary">
            {gettext("Add invoice")}
          </.button>
        </.form>
      </.can>

      <p :if={@invoices == []} id="no_invoices" class="text-base-content/70">
        {gettext("No invoices yet.")}
      </p>

      <ul class="space-y-2">
        <li
          :for={invoice <- @invoices}
          id={"invoice_#{invoice.id}"}
          class="flex justify-between rounded-box border border-base-300 p-4"
        >
          <span><strong>{invoice.number}</strong> &middot; {invoice.customer}</span>
          <span>{format_cents(invoice.amount_cents)}</span>
        </li>
      </ul>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(form: to_form(Invoices.change_invoice(), as: "invoice"))
     |> load()}
  end

  def handle_event("validate", %{"invoice" => params}, socket) do
    changeset = Invoices.change_invoice(params) |> Map.put(:action, :validate)
    {:noreply, assign(socket, form: to_form(changeset, as: "invoice"))}
  end

  def handle_event("save", %{"invoice" => params}, socket) do
    case Invoices.create_invoice(socket.assigns.current_scope, params) do
      {:ok, _invoice} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Invoice added."))
         |> assign(form: to_form(Invoices.change_invoice(), as: "invoice"))
         |> load()}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, as: "invoice"))}
    end
  end

  defp load(socket),
    do: assign(socket, invoices: Invoices.list_invoices(socket.assigns.current_scope))

  defp format_cents(cents), do: :erlang.float_to_binary(cents / 100, decimals: 2)
end
