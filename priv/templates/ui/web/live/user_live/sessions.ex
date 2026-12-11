defmodule @@WEB_MODULE@@.UserLive.Sessions do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Accounts, Auth}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Your devices and sessions")}
        <:subtitle>
          {gettext("Where you are signed in. Sign out of any you do not recognise.")}
        </:subtitle>
        <:actions>
          <.link navigate={~p"/users/settings"} class="btn btn-soft">{gettext("Back")}</.link>
        </:actions>
      </.header>

      <ul id="sessions" class="space-y-2">
        <li
          :for={session <- @sessions}
          id={"session_#{session.id}"}
          class="flex items-center justify-between rounded-box border border-base-300 p-4"
        >
          <div>
            <p class="font-semibold">
              {session.device || gettext("Unknown device")}
              <.badge :if={session.current?} variant="success" class="ml-2">
                {gettext("This device")}
              </.badge>
            </p>
            <p class="text-sm text-base-content/70">
              <span :if={session.ip}>{session.ip} &middot;</span>
              {gettext("Signed in %{time}", time: format_time(session.inserted_at))}
              <span :if={session.remember_me}>&middot; {gettext("Remembered")}</span>
            </p>
          </div>
          <button
            :if={!session.current?}
            id={"revoke_#{session.id}"}
            phx-click="revoke"
            phx-value-id={session.id}
            data-confirm={gettext("Sign out this device?")}
            class="btn btn-sm btn-soft btn-error"
          >
            {gettext("Sign out")}
          </button>
        </li>
      </ul>
    </Layouts.app>
    """
  end

  def mount(_params, session, socket) do
    {:ok, socket |> assign(token: session["user_token"]) |> load()}
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    case Accounts.revoke_user_session(socket.assigns.current_scope.user, id) do
      {:ok, token} ->
        # Closes any page the signed-out device has open.
        Auth.disconnect_sessions([token])
        {:noreply, socket |> put_flash(:info, gettext("Device signed out.")) |> load()}

      :error ->
        {:noreply,
         socket |> put_flash(:error, gettext("That session is already gone.")) |> load()}
    end
  end

  defp load(socket) do
    sessions =
      Accounts.list_user_sessions(socket.assigns.current_scope.user, socket.assigns.token)

    assign(socket, sessions: sessions)
  end

  defp format_time(datetime), do: Calendar.strftime(datetime, "%d %b %Y, %H:%M UTC")
end
