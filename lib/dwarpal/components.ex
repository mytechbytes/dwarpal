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

  attr(:scope, :any, required: true, doc: "The `current_scope` assign.")
  attr(:app, :string, required: true, doc: "The app id, such as \"gst\".")
  slot(:inner_block, required: true, doc: "Shown when the app is on in the workspace.")
  slot(:otherwise, doc: "Shown when it is not.")

  @doc """
  Shows its content only when the app is switched on in the workspace (AP-02).
  Like `can/1`, this hides links; guard the routes with `Dwarpal.Apps.require!/2`.
  """
  def app_enabled(assigns) do
    assigns = assign(assigns, :on?, Dwarpal.Apps.enabled?(assigns.scope, assigns.app))

    ~H"""
    <%= if @on? do %>
      {render_slot(@inner_block)}
    <% else %>
      {render_slot(@otherwise)}
    <% end %>
    """
  end

  attr(:current_scope, :any, required: true, doc: "The `current_scope` assign.")

  attr(:stop_path, :string,
    default: "/impersonation",
    doc: "Where the \"Stop\" button leaves the impersonation (a `DELETE`)."
  )

  @doc """
  A banner shown on every page while a platform operator is impersonating
  someone (AD-03), so the operator always knows whose view they are seeing and
  can leave it. Renders nothing when no impersonation is active.

  Put it at the top of your app layout:

      <Dwarpal.Components.impersonation_banner current_scope={@current_scope} />

  The "Stop" button sends a `DELETE` to `stop_path` (by default `/impersonation`,
  the route `mix dwarpal.install` adds), which calls
  `Dwarpal.Auth.stop_impersonating/1`.
  """
  def impersonation_banner(assigns) do
    ~H"""
    <div
      :if={@current_scope && Dwarpal.Scope.impersonating?(@current_scope)}
      id="impersonation_banner"
      role="alert"
      class="flex items-center justify-center gap-3 bg-warning px-4 py-2 text-sm font-medium text-warning-content"
    >
      <span>You are viewing the app as {@current_scope.user.email}.</span>
      <.link href={@stop_path} method="delete" class="btn btn-xs btn-neutral">
        Stop impersonating
      </.link>
    </div>
    """
  end
end
