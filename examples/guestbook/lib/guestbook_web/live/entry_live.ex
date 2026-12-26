defmodule GuestbookWeb.EntryLive do
  use GuestbookWeb, :live_view

  alias Guestbook.Entries

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>Guestbook</.header>
        <.form for={@form} id="entry_form" phx-submit="create" class="space-y-3">
          <.input field={@form[:body]} type="textarea" label="Your message" />
          <.button variant="primary" size="sm">Sign the book</.button>
        </.form>
        <ul id="entries" class="divide-y divide-line">
          <li
            :for={entry <- @entries}
            id={"entry_#{entry.id}"}
            class="flex justify-between gap-3 py-3"
          >
            <div class="min-w-0">
              <p class="break-words">{entry.body}</p>
              <p class="text-xs text-ink-muted">{entry.user.name || "Someone"}</p>
            </div>
            <.button
              :if={entry.user_id == @current_scope.user.id}
              size="sm"
              phx-click="delete"
              phx-value-id={entry.id}
              id={"delete_#{entry.id}"}
            >
              Delete
            </.button>
          </li>
        </ul>
      </div>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket), do: {:ok, load(socket)}

  def handle_event("create", %{"entry" => params}, socket) do
    case Entries.create_entry(socket.assigns.current_scope, params) do
      {:ok, _} -> {:noreply, load(socket)}
      {:error, changeset} -> {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    :ok = Entries.delete_entry(socket.assigns.current_scope, id)
    {:noreply, load(socket)}
  end

  defp load(socket),
    do: assign(socket, entries: Entries.list_entries(), form: to_form(Entries.change_entry()))
end
