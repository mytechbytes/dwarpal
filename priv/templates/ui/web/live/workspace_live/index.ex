defmodule @@WEB_MODULE@@.WorkspaceLive.Index do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Workspaces

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Your workspaces")}
        <:subtitle>{gettext("Pick a workspace to work in, or create a new one.")}</:subtitle>
        <:actions>
          <.link navigate={~p"/workspaces/new"} id="new_workspace" class="btn btn-primary">
            {gettext("New workspace")}
          </.link>
        </:actions>
      </.header>

      <p :if={@workspaces == []} id="no_workspaces" class="text-base-content/70">
        {gettext("You do not belong to a workspace yet.")}
      </p>

      <ul class="space-y-2">
        <li
          :for={{workspace, membership} <- @workspaces}
          id={"workspace_#{workspace.slug}"}
          class="flex items-center justify-between rounded-box border border-base-300 p-4"
        >
          <div>
            <.link navigate={Workspaces.path(workspace)} class="font-semibold hover:underline">
              {workspace.name}
            </.link>
            <p class="text-sm text-base-content/70">
              {Enum.join(membership.roles, ", ")}
              <.badge :if={workspace.id == @last_workspace_id} class="ml-2">
                {gettext("Last used")}
              </.badge>
            </p>
          </div>
          <.link navigate={Workspaces.path(workspace)} class="btn btn-sm btn-soft">
            {gettext("Open")}
          </.link>
        </li>
      </ul>

      <section :if={@deleted != []} id="deleted_workspaces" class="mt-10">
        <.header>
          {gettext("Recently deleted")}
          <:subtitle>{gettext("Restore a workspace before it is permanently removed.")}</:subtitle>
        </.header>

        <ul class="space-y-2">
          <li
            :for={workspace <- @deleted}
            id={"deleted_workspace_#{workspace.slug}"}
            class="flex items-center justify-between rounded-box border border-base-300 p-4"
          >
            <span class="font-semibold text-base-content/70">{workspace.name}</span>
            <button
              phx-click="restore"
              phx-value-id={workspace.id}
              class="btn btn-sm btn-soft"
            >
              {gettext("Restore")}
            </button>
          </li>
        </ul>
      </section>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    # A dedicated instance (WS-15) has one workspace and no picker.
    if Workspaces.dedicated?() do
      {:ok, push_navigate(socket, to: Workspaces.path(Workspaces.dedicated()))}
    else
      {:ok, load(socket)}
    end
  end

  def handle_event("restore", %{"id" => id}, socket) do
    case Workspaces.restore_workspace(socket.assigns.current_scope.user, id) do
      {:ok, workspace} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("%{name} restored.", name: workspace.name))
         |> load()}

      {:error, :expired} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("That workspace can no longer be restored."))
         |> load()}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, gettext("That workspace could not be restored."))}
    end
  end

  defp load(socket) do
    user = socket.assigns.current_scope.user

    assign(socket,
      workspaces: Workspaces.list_workspaces(user),
      deleted: Workspaces.list_deleted_workspaces(user),
      last_workspace_id: user.last_workspace_id
    )
  end
end
