defmodule NotesWeb.NoteLive do
  use NotesWeb, :live_view

  alias Notes.Notebook

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>My notes</.header>
        <.form for={@form} id="note_form" phx-submit="create" class="space-y-3">
          <.input field={@form[:body]} type="textarea" label="New note" />
          <.button variant="primary" size="sm">Save</.button>
        </.form>
        <p :if={@notes == []} class="text-sm text-ink-muted">No notes yet.</p>
        <ul id="notes" class="divide-y divide-line">
          <li :for={note <- @notes} id={"note_#{note.id}"} class="flex justify-between gap-3 py-3">
            <p class="min-w-0 break-words">{note.body}</p>
            <.button size="sm" phx-click="delete" phx-value-id={note.id} id={"delete_#{note.id}"}>
              Delete
            </.button>
          </li>
        </ul>
      </div>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket), do: {:ok, load(socket)}

  def handle_event("create", %{"note" => params}, socket) do
    case Notebook.create_note(socket.assigns.current_scope, params) do
      {:ok, _} -> {:noreply, load(socket)}
      {:error, changeset} -> {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    :ok = Notebook.delete_note(socket.assigns.current_scope, id)
    {:noreply, load(socket)}
  end

  defp load(socket) do
    assign(socket,
      notes: Notebook.list_notes(socket.assigns.current_scope),
      form: to_form(Notebook.change_note())
    )
  end
end
