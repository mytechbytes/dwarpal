defmodule @@WEB_MODULE@@.AdminLive.Workspaces do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Admin, Workspaces}
  alias Dwarpal.Workspaces.Workspace

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-3xl space-y-6">
        <.header>
          {gettext("Workspaces")}
          <:subtitle>{gettext("Search workspaces across the platform.")}</:subtitle>
          <:actions>
            <.link navigate={~p"/admin/users"} class="btn btn-soft" id="admin_users_link">
              {gettext("Users")}
            </.link>
          </:actions>
        </.header>

        <.form for={@form} id="workspace_search_form" phx-change="search" phx-submit="search">
          <.input
            field={@form[:q]}
            type="search"
            placeholder={gettext("Search by name or slug")}
            phx-debounce="300"
          />
        </.form>

        <div :if={@workspaces == []} class="text-sm text-base-content/60" id="no_workspaces">
          {gettext("No workspaces match.")}
        </div>

        <ul :if={@workspaces != []} class="divide-y divide-base-200" id="workspace_list">
          <li :for={workspace <- @workspaces} id={"workspace_#{workspace.id}"} class="py-3 space-y-2">
            <div class="flex items-center justify-between gap-2">
              <div>
                <p class="font-medium">{workspace.name}</p>
                <p class="text-xs text-base-content/60">/{workspace.slug}</p>
              </div>
              <div class="flex gap-1">
                <span
                  :if={workspace.status == "suspended"}
                  class="badge badge-error"
                  id={"ws_suspended_#{workspace.id}"}
                >
                  {gettext("Suspended")}
                </span>
                <span :if={workspace.deleted_at} class="badge badge-warning">
                  {gettext("Deleted")}
                </span>
              </div>
            </div>

            <div :if={@can_suspend and is_nil(workspace.deleted_at)} class="flex flex-wrap gap-2">
              <.button
                :if={workspace.status != "suspended"}
                phx-click="suspend"
                phx-value-id={workspace.id}
                class="btn btn-xs btn-soft btn-error"
                id={"suspend_ws_#{workspace.id}"}
                data-confirm={
                  gettext("Suspend this workspace? Members will lose access until it is lifted.")
                }
              >
                {gettext("Suspend")}
              </.button>
              <.button
                :if={workspace.status == "suspended"}
                phx-click="unsuspend"
                phx-value-id={workspace.id}
                class="btn btn-xs btn-soft"
                id={"unsuspend_ws_#{workspace.id}"}
              >
                {gettext("Lift suspension")}
              </.button>
            </div>
          </li>
        </ul>
      </div>
    </Layouts.app>
    """
  end

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_workspaces:read"}})

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(
       form: to_form(%{"q" => ""}),
       can_suspend: Dwarpal.platform_can?(scope, "platform_workspaces:suspend")
     )
     |> search("")}
  end

  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, socket |> assign(form: to_form(%{"q" => q})) |> search(q)}
  end

  def handle_event("suspend", %{"id" => id}, socket),
    do: {:noreply, act(socket, :suspend_workspace, id)}

  def handle_event("unsuspend", %{"id" => id}, socket),
    do: {:noreply, act(socket, :unsuspend_workspace, id)}

  defp act(socket, fun, id) do
    case apply(Workspaces, fun, [socket.assigns.current_scope, id]) do
      {:ok, %Workspace{}} ->
        socket |> put_flash(:info, gettext("Done.")) |> search(current_query(socket))

      {:error, :forbidden} ->
        put_flash(socket, :error, gettext("You are not allowed to do that."))

      {:error, _} ->
        put_flash(socket, :error, gettext("That workspace could not be found."))
    end
  end

  defp search(socket, q) do
    assign(socket, :workspaces, Admin.search_workspaces(socket.assigns.current_scope, q))
  end

  defp current_query(socket), do: socket.assigns.form.params["q"] || ""
end
