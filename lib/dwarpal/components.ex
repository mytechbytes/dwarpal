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

  attr(:workspace, :map, required: true, doc: "The workspace, or nil.")
  attr(:class, :string, default: "rounded-lg border px-4 py-3 text-sm")
  slot(:trial, doc: "Text shown during a trial. Gets the plan status.")
  slot(:read_only, doc: "Text shown when the workspace is read-only. Gets the plan status.")
  slot(:action, doc: "After either text, such as a \"Contact us\" link.")

  @doc """
  Says how many days a trial has left, or that the plan ended and the workspace
  is read-only. Renders nothing otherwise, or with `plans: [enabled: false]`.

      <Dwarpal.Components.plan_status_banner workspace={@current_scope.workspace}>
        <:action><.link href="mailto:sales@example.com">Contact us</.link></:action>
      </Dwarpal.Components.plan_status_banner>
  """
  def plan_status_banner(%{workspace: nil} = assigns), do: ~H""

  def plan_status_banner(assigns) do
    plan = Dwarpal.Plans.status(assigns.workspace)

    state =
      cond do
        not Dwarpal.Plans.writable?(assigns.workspace) -> :read_only
        plan.status == :trial -> :trial
        true -> nil
      end

    assigns = assign(assigns, plan: plan, state: state)

    ~H"""
    <div :if={@state} id="plan_banner" role="status" class={@class} data-state={@state}>
      <%= if @state == :read_only do %>
        <%= if @read_only == [] do %>
          This workspace is read-only because its plan has ended. You can still read and export.
        <% else %>
          {render_slot(@read_only, @plan)}
        <% end %>
      <% else %>
        <%= if @trial == [] do %>
          Days left on your trial: {@plan.days_left}
        <% else %>
          {render_slot(@trial, @plan)}
        <% end %>
      <% end %>
      {render_slot(@action, @plan)}
    </div>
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
      <span>You are viewing the app as {Dwarpal.Accounts.User.label(@current_scope.user)}.</span>
      <.link href={@stop_path} method="delete" class="btn btn-xs btn-neutral">
        Stop impersonating
      </.link>
    </div>
    """
  end

  @doc """
  Lets a member with several roles choose the one they are acting in
  (`role_switching: true`). Renders nothing for anyone with a single role, or
  with switching off. It posts to the route `dwarpal_routes()` adds.

      <Dwarpal.Components.role_switcher current_scope={@current_scope} />
  """
  attr(:current_scope, :any, required: true)

  def role_switcher(assigns), do: Dwarpal.Web.RoleSwitcher.role_switcher(assigns)
end
