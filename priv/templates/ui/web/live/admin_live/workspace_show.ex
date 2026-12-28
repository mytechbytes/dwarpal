defmodule @@WEB_MODULE@@.AdminLive.WorkspaceShow do
  @moduledoc """
  One workspace: who is in it, adding an owner, and an announcement for its
  people. Needs `platform_workspaces:read`; changes need more.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Admin, Announcements, Plans}
  alias @@WEB_MODULE@@.AppShell

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_workspaces:read"}})

  on_mount({Dwarpal.Auth.LiveHooks, {:require_recent_auth, events: ~w(add_owner), builtin: true}})

  @impl true
  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <.header>
        {@workspace.name}
        <:subtitle>/{@workspace.slug}</:subtitle>
        <:actions>
          <.link navigate={Admin.path("/workspaces")} class={button_class("secondary")}>
            {gettext("All workspaces")}
          </.link>
        </:actions>
      </.header>

      <p class="flex flex-wrap gap-1">
        <.badge :if={@workspace.status == "suspended"} variant="error">
          {gettext("Suspended")}
        </.badge>
        <.badge :if={@workspace.deleted_at} variant="warning">{gettext("Deleted")}</.badge>
        <.badge :if={@plan.status == :trial} variant="info">
          {ngettext("Trial, %{count} day left", "Trial, %{count} days left", @plan.days_left)}
        </.badge>
        <.badge :if={@plan.status == :expired} variant="warning">{gettext("Plan ended")}</.badge>
      </p>

      <.card id="workspace_members">
        <:title>{gettext("Members")}</:title>
        <ul class="divide-y divide-line">
          <li
            :for={member <- @members}
            id={"member_#{member.user_id}"}
            class="flex flex-wrap items-center justify-between gap-2 py-2 text-sm"
          >
            <span>{Dwarpal.Accounts.User.label(member.user)}</span>
            <span class="flex gap-1">
              <.badge :for={role <- member.roles} variant="primary">{role}</.badge>
            </span>
          </li>
        </ul>
        <form
          :if={@can_manage}
          id="add_owner_form"
          phx-submit="add_owner"
          class="flex flex-wrap items-end gap-3"
        >
          <div class="w-72">
            <.input
              id="owner_email"
              name="email"
              value=""
              type="email"
              label={gettext("Add an owner by email")}
              required
            />
          </div>
          <.button>{gettext("Add owner")}</.button>
        </form>
      </.card>

      <.card :if={@can_announce} id="workspace_announcement" class="max-w-2xl">
        <:title>{gettext("Announcement")}</:title>
        <form id="announcement_form" phx-submit="announce" class="space-y-3">
          <.input
            id="announcement_message"
            name="message"
            value={@announcement}
            type="textarea"
            maxlength="500"
            label={gettext("Shown to the people of this workspace")}
          />
          <.button variant="primary">{gettext("Save")}</.button>
        </form>
        <p class="text-xs text-ink-muted">{gettext("Save it empty to take it down.")}</p>
      </.card>
    </AppShell.admin>
    """
  end

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    scope = socket.assigns.current_scope

    case Admin.get_workspace(scope, id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, gettext("That workspace could not be found."))
         |> push_navigate(to: Admin.path("/workspaces"))}

      workspace ->
        {:ok,
         socket
         |> assign(
           page_title: workspace.name,
           workspace: workspace,
           can_manage: Dwarpal.platform_can?(scope, "platform_workspaces:manage"),
           can_announce: Dwarpal.platform_can?(scope, "platform_settings:manage")
         )
         |> load()}
    end
  end

  @impl true
  def handle_event("add_owner", %{"email" => email}, socket) do
    %{current_scope: scope, workspace: workspace} = socket.assigns

    socket =
      case Admin.add_owner(scope, workspace.id, email) do
        :ok -> put_flash(socket, :info, gettext("Owner added."))
        {:error, reason} -> put_flash(socket, :error, error(reason))
      end

    {:noreply, load(socket)}
  end

  def handle_event("announce", %{"message" => message}, socket) do
    %{current_scope: scope, workspace: workspace} = socket.assigns

    result =
      if String.trim(message) == "",
        do: Announcements.delete(scope, workspace: workspace),
        else: Announcements.put(scope, message, workspace: workspace)

    socket =
      if result == :ok,
        do: put_flash(socket, :info, gettext("Saved.")),
        else: put_flash(socket, :error, gettext("That could not be changed."))

    {:noreply, load(socket)}
  end

  defp error(:user_not_found), do: gettext("No account has that email address.")
  defp error(:unconfirmed), do: gettext("That person has not confirmed their email address.")
  defp error(:not_found), do: gettext("That workspace could not be found.")
  defp error(_), do: gettext("You are not allowed to do that.")

  defp load(socket) do
    %{current_scope: scope, workspace: workspace} = socket.assigns

    assign(socket,
      members: Admin.list_workspace_members(scope, workspace),
      plan: Plans.status(workspace),
      announcement: Announcements.get(workspace)
    )
  end
end
