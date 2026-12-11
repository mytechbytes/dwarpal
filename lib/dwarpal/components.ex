defmodule Dwarpal.Components do
  @moduledoc """
  Function components for permission-aware templates (RP-05).

      import Dwarpal.Components

      <.can scope={@current_scope} permission="invoice:create">
        <.link navigate={~p"/invoices/new"}>New invoice</.link>
        <:otherwise>
          <span class="text-base-content/60">You can view invoices but not create them.</span>
        </:otherwise>
      </.can>

  Hiding a button is only a convenience. The route or event it leads to must
  still be guarded with `Dwarpal.authorize!/2` or the guards.
  """
  use Phoenix.Component

  attr(:scope, :any, required: true, doc: "The `current_scope` assign.")
  attr(:permission, :string, required: true, doc: "The workspace permission needed.")
  attr(:platform, :boolean, default: false, doc: "Check a platform permission instead.")
  slot(:inner_block, required: true, doc: "Shown when the scope holds the permission.")
  slot(:otherwise, doc: "Shown when it does not.")

  def can(assigns) do
    assigns = assign(assigns, :allowed?, allowed?(assigns))

    ~H"""
    <%= if @allowed? do %>
      {render_slot(@inner_block)}
    <% else %>
      {render_slot(@otherwise)}
    <% end %>
    """
  end

  defp allowed?(%{platform: true, scope: scope, permission: permission}),
    do: Dwarpal.platform_can?(scope, permission)

  defp allowed?(%{scope: scope, permission: permission}), do: Dwarpal.can?(scope, permission)
end
