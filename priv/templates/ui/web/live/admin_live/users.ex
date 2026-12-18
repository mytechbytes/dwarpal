defmodule @@WEB_MODULE@@.AdminLive.Users do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Accounts, Admin, Impersonation}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-3xl space-y-6">
        <.header>
          {gettext("Users")}
          <:subtitle>{gettext("Search accounts across the platform.")}</:subtitle>
          <:actions>
            <%!-- /admin/workspaces only exists where the app has workspaces,
                  so this uses a plain path rather than a verified route. --%>
            <.link
              :if={@show_workspaces}
              navigate="/admin/workspaces"
              class="btn btn-soft"
              id="admin_workspaces_link"
            >
              {gettext("Workspaces")}
            </.link>
          </:actions>
        </.header>

        <.form for={@form} id="user_search_form" phx-change="search" phx-submit="search">
          <.input
            field={@form[:q]}
            type="search"
            placeholder={gettext("Search by email or name")}
            phx-debounce="300"
          />
        </.form>

        <div :if={@users == []} class="text-sm text-base-content/60" id="no_users">
          {gettext("No users match.")}
        </div>

        <ul :if={@users != []} class="divide-y divide-base-200" id="user_list">
          <li :for={user <- @users} id={"user_#{user.id}"} class="py-3 space-y-2">
            <div class="flex items-center justify-between gap-2">
              <div>
                <p class="font-medium">{user.email}</p>
                <p :if={user.name} class="text-xs text-base-content/60">{user.name}</p>
              </div>
              <div class="flex gap-1">
                <span
                  :if={Accounts.suspended?(user)}
                  class="badge badge-error"
                  id={"suspended_#{user.id}"}
                >
                  {gettext("Suspended")}
                </span>
                <span :if={Accounts.locked?(user)} class="badge badge-warning">
                  {gettext("Locked")}
                </span>
              </div>
            </div>

            <div :if={@can_manage} class="flex flex-wrap gap-2">
              <.button
                :if={not Accounts.suspended?(user)}
                phx-click="suspend"
                phx-value-id={user.id}
                class="btn btn-xs btn-soft btn-error"
                id={"suspend_#{user.id}"}
                data-confirm={
                  gettext("Suspend this account? They will be signed out and cannot sign in.")
                }
              >
                {gettext("Suspend")}
              </.button>
              <.button
                :if={Accounts.suspended?(user)}
                phx-click="unsuspend"
                phx-value-id={user.id}
                class="btn btn-xs btn-soft"
                id={"unsuspend_#{user.id}"}
              >
                {gettext("Lift suspension")}
              </.button>
              <.button
                phx-click="reset"
                phx-value-id={user.id}
                class="btn btn-xs btn-soft"
                id={"reset_#{user.id}"}
                data-confirm={gettext("Sign this user out everywhere and clear any lockout?")}
              >
                {gettext("Reset sign-in")}
              </.button>
              <.form
                :if={@can_impersonate and not Accounts.suspended?(user)}
                for={@impersonate_form}
                action={~p"/impersonate/#{user.id}"}
                method="post"
                class="inline"
              >
                <.button class="btn btn-xs btn-soft" id={"impersonate_#{user.id}"}>
                  {gettext("Impersonate")}
                </.button>
              </.form>
            </div>
          </li>
        </ul>
      </div>
    </Layouts.app>
    """
  end

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_users:read"}})

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(
       form: to_form(%{"q" => ""}),
       impersonate_form: to_form(%{}, as: "impersonate"),
       show_workspaces: Dwarpal.Tenancy.workspace_screens?(Dwarpal.Tenancy.current()),
       can_manage: Dwarpal.platform_can?(scope, "platform_users:manage"),
       can_impersonate:
         Impersonation.enabled?() and
           Dwarpal.platform_can?(scope, Impersonation.permission())
     )
     |> search("")}
  end

  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, socket |> assign(form: to_form(%{"q" => q})) |> search(q)}
  end

  def handle_event("suspend", %{"id" => id}, socket),
    do: {:noreply, act(socket, :suspend_user, id)}

  def handle_event("unsuspend", %{"id" => id}, socket),
    do: {:noreply, act(socket, :unsuspend_user, id)}

  def handle_event("reset", %{"id" => id}, socket),
    do: {:noreply, act(socket, :reset_sign_in, id)}

  defp act(socket, fun, id) do
    case apply(Admin, fun, [socket.assigns.current_scope, id]) do
      {:ok, _user} ->
        socket |> put_flash(:info, gettext("Done.")) |> search(current_query(socket))

      {:error, :forbidden} ->
        put_flash(socket, :error, gettext("You are not allowed to do that."))

      {:error, _} ->
        put_flash(socket, :error, gettext("That user could not be found."))
    end
  end

  defp search(socket, q) do
    assign(socket, :users, Admin.search_users(socket.assigns.current_scope, q))
  end

  defp current_query(socket), do: socket.assigns.form.params["q"] || ""
end
