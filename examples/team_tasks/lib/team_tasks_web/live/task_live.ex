defmodule TeamTasksWeb.TaskLive do
  use TeamTasksWeb, :live_view

  on_mount {Dwarpal.Auth.LiveHooks, {:require_app, :tasks}}
  on_mount {Dwarpal.Auth.LiveHooks, {:require_permission, "task:read"}}

  alias TeamTasks.Tasks

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>Tasks</.header>
        <.form
          :if={Dwarpal.can?(@current_scope, "task:write")}
          for={@form}
          id="task_form"
          phx-submit="create"
          class="space-y-3"
        >
          <.input field={@form[:title]} type="text" label="New task" />
          <.button variant="primary" size="sm">Add</.button>
        </.form>
        <p :if={@tasks == []} class="text-sm text-ink-muted">No tasks yet.</p>
        <ul id="tasks" class="divide-y divide-line">
          <li :for={task <- @tasks} id={"task_#{task.id}"} class="flex justify-between gap-3 py-3">
            <p class={["min-w-0 break-words", task.done && "line-through text-ink-muted"]}>
              {task.title}
            </p>
            <div class="flex gap-2">
              <.button
                :if={Dwarpal.can?(@current_scope, "task:write")}
                size="sm"
                phx-click="toggle"
                phx-value-id={task.id}
                id={"toggle_#{task.id}"}
              >
                {if task.done, do: "Reopen", else: "Done"}
              </.button>
              <.button
                :if={Dwarpal.can?(@current_scope, "task:delete")}
                size="sm"
                phx-click="delete"
                phx-value-id={task.id}
                id={"delete_#{task.id}"}
              >
                Delete
              </.button>
            </div>
          </li>
        </ul>
      </div>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket), do: {:ok, load(socket)}

  def handle_event("create", %{"task" => params}, socket) do
    case Tasks.create_task(socket.assigns.current_scope, params) do
      {:ok, _} -> {:noreply, load(socket)}
      {:error, changeset} -> {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    :ok = Tasks.toggle_task(socket.assigns.current_scope, id)
    {:noreply, load(socket)}
  end

  def handle_event("delete", %{"id" => id}, socket) do
    :ok = Tasks.delete_task(socket.assigns.current_scope, id)
    {:noreply, load(socket)}
  end

  defp load(socket) do
    assign(socket,
      tasks: Tasks.list_tasks(socket.assigns.current_scope),
      form: to_form(Tasks.change_task())
    )
  end
end
