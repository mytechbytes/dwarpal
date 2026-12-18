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
          <.link navigate={~p"/users/settings"} class={button_class(nil)}>{gettext("Back")}</.link>
          <button
            :if={Enum.any?(@sessions, &(!&1.current?))}
            id="revoke_others"
            phx-click="revoke_others"
            data-confirm={gettext("Sign out of all other devices?")}
            class={button_class("danger-soft")}
          >
            {gettext("Sign out all other devices")}
          </button>
        </:actions>
      </.header>

      <ul id="sessions" class="space-y-2">
        <li
          :for={session <- @sessions}
          id={"session_#{session.id}"}
          class="flex items-center justify-between rounded-card border border-line p-4"
        >
          <div>
            <p class="font-semibold">
              {session.device || gettext("Unknown device")}
              <.badge :if={session.current?} variant="success" class="ml-2">
                {gettext("This device")}
              </.badge>
            </p>
            <p class="text-sm text-ink-muted">
              <span :if={session.ip}>{session.ip} &middot;</span>
              {gettext("Last active %{time}", time: format_time(session.last_used_at))}
              <span :if={session.remember_me}>&middot; {gettext("Remembered")}</span>
            </p>
          </div>
          <button
            :if={!session.current?}
            id={"revoke_#{session.id}"}
            phx-click="revoke"
            phx-value-id={session.id}
            data-confirm={gettext("Sign out this device?")}
            class={button_class("danger-soft", "sm")}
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

  def handle_event("revoke_others", _params, socket) do
    tokens =
      Accounts.revoke_other_user_sessions(
        socket.assigns.current_scope.user,
        socket.assigns.token
      )

    # Closes any pages those devices have open.
    Auth.disconnect_sessions(tokens)

    {:noreply, socket |> put_flash(:info, gettext("Signed out of your other devices.")) |> load()}
  end

  defp load(socket) do
    sessions =
      Accounts.list_user_sessions(socket.assigns.current_scope.user, socket.assigns.token)

    assign(socket, sessions: sessions)
  end

  defp format_time(datetime), do: Calendar.strftime(datetime, "%d %b %Y, %H:%M UTC")
end
