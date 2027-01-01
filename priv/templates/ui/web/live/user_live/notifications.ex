defmodule @@WEB_MODULE@@.UserLive.Notifications do
  @moduledoc """
  The person's notifications (NT-08): the list, and which kinds are also
  emailed. Under a workspace's address the list holds that workspace's only.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Notifications
  alias @@WEB_MODULE@@.ListParams

  @per_page 20

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Notifications")}
          <:subtitle>{gettext("What happened, and what you hear about by email.")}</:subtitle>
          <:actions>
            <button
              :if={@live_action != :preferences && @unread > 0}
              type="button"
              id="mark_all_read"
              phx-click="mark_all_read"
              class={button_class("secondary")}
            >
              {gettext("Mark all as read")}
            </button>
          </:actions>
        </.header>

        <.tabs :if={@live_action != :workspace} label={gettext("Notifications")}>
          <:tab navigate={~p"/users/notifications"} active={@live_action == :index}>
            {gettext("Inbox")}
          </:tab>
          <:tab navigate={~p"/users/settings/notifications"} active={@live_action == :preferences}>
            {gettext("Email preferences")}
          </:tab>
        </.tabs>

        <%= if @live_action != :preferences do %>
          <.empty_state :if={@info.rows == []} title={gettext("No notifications")}>
            {gettext("You are all caught up.")}
          </.empty_state>

          <.table
            :if={@info.rows != []}
            id="notifications"
            rows={@info.rows}
            row_id={&"notification_#{&1.id}"}
          >
            <:col :let={note} label={gettext("Notification")}>
              <span class={["block", is_nil(note.read_at) && "font-semibold"]}>{note.title}</span>
              <span :if={note.body} class="block text-sm text-ink-muted">{note.body}</span>
              <span class="mt-0.5 block text-xs text-ink-muted">
                <.local_time id={"note_time_#{note.id}"} at={note.inserted_at} zone={@zone}
    locale={@current_scope.user.locale} />
              </span>
              <.badge :if={is_nil(note.read_at)} variant="primary" class="mt-1">
                {gettext("Unread")}
              </.badge>
            </:col>
            <:action :let={note}>
              <div class="flex justify-end gap-2">
                <button
                  :if={note.path}
                  type="button"
                  id={"open_#{note.id}"}
                  phx-click="open"
                  phx-value-id={note.id}
                  class={button_class("secondary", "sm")}
                >
                  {gettext("Open")}
                </button>
                <button
                  :if={is_nil(note.read_at)}
                  type="button"
                  id={"read_#{note.id}"}
                  phx-click="read"
                  phx-value-id={note.id}
                  class={button_class("ghost", "sm")}
                >
                  {gettext("Mark as read")}
                </button>
              </div>
            </:action>
          </.table>

          <.list_footer info={@info} path={&inbox_path(@live_action, @current_scope, &1)} />
        <% else %>
          <.empty_state :if={@kinds == []} title={gettext("No emails to choose")}>
            {gettext("Notifications here are not sent by email.")}
          </.empty_state>

          <form :if={@kinds != []} id="notification_preferences" phx-change="preferences">
            <fieldset class="space-y-3 rounded-card border border-line bg-surface p-5">
              <legend class="sr-only">{gettext("Email preferences")}</legend>
              <label :for={kind <- @kinds} class="flex items-center gap-3 text-sm">
                <input type="hidden" name={"email[#{kind.id}]"} value={to_string(kind.required?)} />
                <input
                  type="checkbox"
                  id={"email_#{kind.id}"}
                  name={"email[#{kind.id}]"}
                  value="true"
                  checked={kind.on?}
                  disabled={kind.required?}
                  class="size-4"
                />
                <span>
                  {kind.name}
                  <span :if={kind.required?} class="block text-xs text-ink-muted">
                    {gettext("Always sent")}
                  </span>
                </span>
              </label>
            </fieldset>
          </form>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if Notifications.enabled?() do
      {:ok, assign(socket, zone: Dwarpal.TimeZones.for_scope(socket.assigns.current_scope))}
    else
      {:ok, push_navigate(socket, to: ~p"/users/settings")}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    page = ListParams.parse(params, %{}).page
    {:noreply, socket |> assign(page: page) |> load()}
  end

  @impl true
  def handle_event("read", %{"id" => id}, socket) do
    _ = Notifications.mark_read(user(socket), id)
    {:noreply, load(socket)}
  end

  def handle_event("open", %{"id" => id}, socket) do
    case Notifications.get(user(socket), id) do
      %{path: "/" <> _} = note ->
        _ = Notifications.mark_read(user(socket), id)
        destination = Dwarpal.Workspaces.Destination.to(Notifications.link(note))
        {:noreply, redirect(socket, destination)}

      _ ->
        {:noreply, load(socket)}
    end
  end

  def handle_event("mark_all_read", _params, socket) do
    Notifications.mark_all_read(user(socket), filter(socket))
    {:noreply, load(socket)}
  end

  def handle_event("preferences", %{"email" => choices}, socket) do
    for %{id: id, required?: false} <- socket.assigns.kinds, value = choices[id] do
      :ok = Notifications.set_email(user(socket), id, value == "true")
    end

    {:noreply, socket |> put_flash(:info, gettext("Preferences saved.")) |> load()}
  end

  # Something arrived or was read elsewhere. The header count is updated by
  # `Dwarpal.Auth.LiveHooks`; this keeps the list in step.
  @impl true
  def handle_info({:dwarpal, :notifications_changed, _}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp load(%{assigns: %{live_action: action, page: page}} = socket)
       when action != :preferences do
    user = user(socket)
    filter = filter(socket)
    window = ListParams.window(Notifications.count(user, filter), page, @per_page)
    rows = Notifications.list(user, filter ++ [limit: @per_page, offset: window.offset])

    assign(socket,
      unread: Notifications.unread_count(user, filter),
      info: Map.put(window, :rows, rows)
    )
  end

  defp load(socket) do
    user = user(socket)

    kinds =
      for {id, opts} <- Notifications.kinds(), opts[:email] do
        %{
          id: Atom.to_string(id),
          name: opts[:name],
          required?: opts[:required] == true,
          on?: Notifications.email?(user, id)
        }
      end

    assign(socket, unread: 0, kinds: kinds)
  end

  defp user(socket), do: socket.assigns.current_scope.user

  defp filter(%{assigns: %{live_action: :workspace, current_scope: scope}}),
    do: [workspace: scope.workspace]

  defp filter(_socket), do: []

  defp inbox_path(:workspace, scope, page) do
    path = Dwarpal.Workspaces.path(scope.workspace, "/notifications")
    ListParams.path(path, %{"page" => page})
  end

  defp inbox_path(_action, _scope, page),
    do: ListParams.path(~p"/users/notifications", %{"page" => page})
end
