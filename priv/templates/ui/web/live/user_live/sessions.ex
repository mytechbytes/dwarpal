defmodule @@WEB_MODULE@@.UserLive.Sessions do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Accounts, Auth}
  alias @@WEB_MODULE@@.ListParams

  @per_page 10

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Your devices and sessions")}
          <:subtitle>
            {gettext("Where you are signed in. Sign out of any you do not recognise.")}
          </:subtitle>
          <:actions>
            <button
              :if={Enum.any?(@all, &(!&1.current?))}
              id="revoke_others"
              phx-click="revoke_others"
              data-confirm={gettext("Sign out of all other devices?")}
              class={button_class("danger-soft")}
            >
              {gettext("Sign out all other devices")}
            </button>
          </:actions>
        </.header>

        <.profile_tabs active={:sessions} />

        <.list_toolbar
          id="session_search"
          q={@state.q}
          label={gettext("Search sessions")}
          placeholder={gettext("Search by device or address")}
          drawer="session_filters_drawer"
          count={ListParams.count(@state)}
        >
          {ngettext("%{count} session", "%{count} sessions", @info.total)}
        </.list_toolbar>

        <.applied_filters
          state={@state}
          clear_path={sessions_path(%{})}
          chips={[
            {gettext("Search"), "q", if(@state.q == "", do: [], else: [@state.q])},
            {gettext("Device"), "device", Enum.map(@state.filters["device"], &device_label/1)}
          ]}
        />

        <.empty_state :if={@info.rows == []} title={gettext("No sessions match")}>
          {gettext("Try a different search, or clear the filters.")}
        </.empty_state>

        <.table
          :if={@info.rows != []}
          id="sessions"
          sort={@state.sort}
          sort_path={&sessions_path(ListParams.query(%{@state | sort: &1}))}
          rows={@info.rows}
          row_id={&"session_#{&1.id}"}
        >
          <:col :let={session} label={gettext("Device")} sort="device">
            <span class="font-semibold">{session.device || gettext("Unknown device")}</span>
            <.badge :if={session.current?} variant="success" class="ml-2">
              {gettext("This device")}
            </.badge>
            <.badge :if={session.remember_me} class="ml-1">{gettext("Remembered")}</.badge>
            <p class="mt-0.5 text-xs text-ink-muted">
              <span :if={session.ip}>{session.ip} &middot;</span>
              <%!-- The time is an element, so the sentence is split around it. --%>
              <% [before_time, after_time] =
                String.split(gettext("Last active %{time}", time: "\0"), "\0", parts: 2) %>
              {before_time}<.local_time
                id={"last_active_#{session.id}"}
                at={session.last_used_at}
                zone={@zone}
                locale={@current_scope.user.locale}
              />{after_time}
            </p>
          </:col>
          <:action :let={session}>
            <div :if={!session.current?} class="flex justify-end">
              <button
                id={"revoke_#{session.id}"}
                phx-click="revoke"
                phx-value-id={session.id}
                data-confirm={gettext("Sign out this device?")}
                class={button_class("danger-soft", "sm")}
              >
                {gettext("Sign out")}
              </button>
            </div>
          </:action>
        </.table>

        <.list_footer info={@info} path={&sessions_path(ListParams.query(@state, &1))} />
      </div>

      <.drawer id="session_filters_drawer">
        <:title>{gettext("Filters")}</:title>
        <form id="session_filters" phx-submit="apply_filters">
          <.choice_group
            name="device[]"
            label={gettext("Device")}
            multiple
            hint={gettext("Select one or more")}
            options={[{gettext("This device"), "this"}, {gettext("Other devices"), "other"}]}
            selected={@state.filters["device"]}
          />
          <.filter_actions drawer="session_filters_drawer" reset_path={sessions_path(%{})} />
        </form>
      </.drawer>
    </Layouts.app>
    """
  end

  def mount(_params, session, socket) do
    zone = Dwarpal.TimeZones.for_scope(socket.assigns.current_scope)

    {:ok, assign(socket, token: session["user_token"], zone: zone)}
  end

  # The search, filters and page live in the address.
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket |> assign(state: ListParams.parse(params, %{"device" => ~w(this other)})) |> load()}
  end

  def handle_event("search", params, socket), do: {:noreply, move(socket, :search, params)}
  def handle_event("apply_filters", params, socket), do: {:noreply, move(socket, :apply, params)}
  def handle_event("remove_filter", params, socket), do: {:noreply, move(socket, :remove, params)}
  def handle_event("clear_filter", params, socket), do: {:noreply, move(socket, :clear, params)}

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

  defp move(socket, kind, params) do
    push_patch(socket,
      to: sessions_path(ListParams.next_query(socket.assigns.state, kind, params))
    )
  end

  defp sort_keys do
    %{
      "device" => & &1.device
    }
  end

  defp load(socket) do
    %{state: state} = socket.assigns

    all = Accounts.list_user_sessions(socket.assigns.current_scope.user, socket.assigns.token)

    rows =
      Enum.filter(all, fn session ->
        haystack = String.downcase("#{session.device} #{session.ip}")

        (state.q == "" or String.contains?(haystack, String.downcase(state.q))) and
          (state.filters["device"] == [] or
             if(session.current?, do: "this", else: "other") in state.filters["device"])
      end)

    assign(socket,
      all: all,
      info:
        ListParams.paginate(
          ListParams.sort_rows(rows, state.sort, sort_keys()),
          state.page,
          @per_page
        )
    )
  end

  defp device_label("this"), do: gettext("This device")
  defp device_label("other"), do: gettext("Other devices")

  defp sessions_path(query), do: ListParams.path(~p"/users/sessions", query)
end
