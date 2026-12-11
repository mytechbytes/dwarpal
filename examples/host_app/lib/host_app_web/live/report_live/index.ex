defmodule HostAppWeb.ReportLive.Index do
  use HostAppWeb, :live_view

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Reports")}
        <:subtitle>{@current_scope.workspace.name}</:subtitle>
      </.header>
      <p id="reports_page" class="text-base-content/70">
        {gettext("Reports are on for this workspace.")}
      </p>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket), do: {:ok, socket}
end
