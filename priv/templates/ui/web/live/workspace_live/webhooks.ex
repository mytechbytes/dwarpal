defmodule @@WEB_MODULE@@.WorkspaceLive.Webhooks do
  use @@WEB_MODULE@@, :live_view

  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "webhooks:manage"}})

  alias @@WEB_MODULE@@.ListParams
  alias Dwarpal.Webhooks
  alias Dwarpal.Workspaces

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Webhooks")}
          <:subtitle>{gettext("Send events in this workspace to your own servers.")}</:subtitle>
          <:actions>
            <@@WEB_MODULE@@.DataTools.export_menu
              scope={@current_scope}
              list="webhooks"
              path={Workspaces.path(@current_scope.workspace, "/export/webhooks")}
              query={ListParams.query(@state)}
            />
          </:actions>
        </.header>

        <.alert :if={!@enabled?} kind="info" id="webhooks_off">
          {gettext("Webhooks are not available right now.")}
        </.alert>

        <div :if={@secret} id="webhook_secret_box">
          <.alert kind="success">
            {gettext("Copy the signing secret now. It is not shown again.")}
          </.alert>
          <p class="mt-2 break-all font-mono text-sm" id="webhook_secret">{@secret}</p>
        </div>

        <section :if={@enabled?} class="rounded-card border border-line bg-surface p-4 shadow-card">
          <h2 class="font-semibold text-ink">{gettext("Add an endpoint")}</h2>
          <.form for={@form} id="webhook_form" phx-submit="create" class="mt-3 space-y-3">
            <.input field={@form[:url]} type="url" label={gettext("Address (https)")} required />
            <fieldset class="flex flex-wrap gap-3">
              <legend class="mb-1 text-sm font-semibold text-ink">{gettext("Events")}</legend>
              <label :for={event <- @events} class="flex items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  name="endpoint[events][]"
                  value={event}
                  class="size-[18px] rounded-[4px] accent-primary"
                />
                {event}
              </label>
            </fieldset>
            <p :for={{message, _} <- @form[:events].errors} class="text-sm font-semibold text-ink">
              {message}
            </p>
            <.button variant="primary" size="sm">{gettext("Add endpoint")}</.button>
          </.form>
        </section>

        <.list_toolbar
          :if={@total > 0}
          id="webhook_search"
          q={@state.q}
          label={gettext("Search webhooks")}
          placeholder={gettext("Search by address or event")}
        >
          {ngettext("%{count} endpoint", "%{count} endpoints", length(@endpoints))}
        </.list_toolbar>

        <p :if={@endpoints == []} id="no_endpoints" class="text-sm text-ink-faint">
          {if @total == 0, do: gettext("No endpoints yet."), else: gettext("No endpoints match.")}
        </p>

        <.table
          :if={@endpoints != []}
          id="endpoints"
          rows={@endpoints}
          row_id={&"endpoint_#{&1.id}"}
          sort={@state.sort}
          sort_path={&hooks_path(@current_scope, ListParams.query(%{@state | sort: &1}))}
        >
          <:col :let={endpoint} label={gettext("Address")} sort="url">
            <p class="break-all font-medium">{endpoint.url}</p>
            <.badge :if={!endpoint.enabled} variant="warning">{gettext("Switched off")}</.badge>
          </:col>
          <:col :let={endpoint} label={gettext("Events")} class="max-sm:hidden">
            <span class="text-xs text-ink-muted">{Enum.join(endpoint.events, ", ")}</span>
          </:col>
          <:col :let={endpoint} label={gettext("Actions")}>
            <div class="flex flex-wrap gap-2">
              <.button
                size="sm"
                phx-click="test"
                phx-value-id={endpoint.id}
                id={"test_#{endpoint.id}"}
              >
                {gettext("Send a test")}
              </.button>
              <.button
                size="sm"
                phx-click="toggle"
                phx-value-id={endpoint.id}
                id={"toggle_#{endpoint.id}"}
              >
                {if endpoint.enabled, do: gettext("Switch off"), else: gettext("Switch on")}
              </.button>
              <.button
                size="sm"
                phx-click="rotate"
                phx-value-id={endpoint.id}
                id={"rotate_#{endpoint.id}"}
                data-confirm={gettext("Make a new signing secret?")}
              >
                {gettext("New secret")}
              </.button>
              <.button
                size="sm"
                variant="danger-soft"
                phx-click="delete"
                phx-value-id={endpoint.id}
                id={"delete_#{endpoint.id}"}
                data-confirm={gettext("Delete this endpoint?")}
              >
                {gettext("Delete")}
              </.button>
            </div>
          </:col>
        </.table>

        <section :if={@deliveries != []} class="space-y-3">
          <h2 class="font-semibold text-ink">{gettext("Recent deliveries")}</h2>
          <.table
            id="deliveries"
            rows={@deliveries}
            row_id={&"delivery_#{&1.delivery.id}"}
            sort={@state.sort}
            sort_path={&hooks_path(@current_scope, ListParams.query(%{@state | sort: &1}))}
          >
            <:col :let={row} label={gettext("Event")} sort="event">
              <span class="font-medium">{row.delivery.event}</span>
              <p class="break-all text-xs text-ink-faint">{row.url}</p>
            </:col>
            <:col :let={row} label={gettext("Time")} sort="time">
              <.local_time
                id={"delivery_time_#{row.delivery.id}"}
                at={row.delivery.inserted_at}
                zone={Dwarpal.TimeZones.for_scope(@current_scope)}
                locale={@current_scope.user.locale}
              />
            </:col>
            <:col :let={row} label={gettext("Status")} sort="status">
              <.badge variant={variant(row.delivery.status)}>{status(row.delivery)}</.badge>
            </:col>
            <:col :let={row} label={gettext("Actions")}>
              <.button
                size="sm"
                phx-click="resend"
                phx-value-id={row.delivery.id}
                id={"resend_#{row.delivery.id}"}
              >
                {gettext("Resend")}
              </.button>
            </:col>
          </.table>
        </section>
      </div>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       enabled?: Webhooks.enabled?(),
       events: Webhooks.events(),
       secret: nil,
       form: blank()
     )}
  end

  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(state: ListParams.parse(params, %{})) |> load()}
  end

  def handle_event("search", params, socket) do
    query = ListParams.next_query(socket.assigns.state, :search, params)
    {:noreply, push_patch(socket, to: hooks_path(socket.assigns.current_scope, query))}
  end

  def handle_event("create", %{"endpoint" => params}, socket) do
    params = Map.put_new(params, "events", [])

    case Webhooks.create_endpoint(scope(socket), params) do
      {:ok, _endpoint, secret} ->
        {:noreply, socket |> assign(secret: secret, form: blank()) |> load()}

      {:error, :forbidden} ->
        {:noreply, forbidden(socket)}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, as: "endpoint", action: :insert))}
    end
  end

  def handle_event("test", %{"id" => id}, socket),
    do: {:noreply, after_change(socket, Webhooks.send_test(scope(socket), id))}

  def handle_event("toggle", %{"id" => id}, socket) do
    enabled? = Enum.any?(socket.assigns.endpoints, &(&1.id == id and &1.enabled))
    result = Webhooks.update_endpoint(scope(socket), id, %{"enabled" => !enabled?})
    {:noreply, after_change(socket, result)}
  end

  def handle_event("rotate", %{"id" => id}, socket) do
    case Webhooks.rotate_secret(scope(socket), id) do
      {:ok, secret} -> {:noreply, assign(socket, secret: secret)}
      error -> {:noreply, after_change(socket, error)}
    end
  end

  def handle_event("delete", %{"id" => id}, socket),
    do: {:noreply, after_change(socket, Webhooks.delete_endpoint(scope(socket), id))}

  def handle_event("resend", %{"id" => id}, socket),
    do: {:noreply, after_change(socket, Webhooks.resend(scope(socket), id))}

  defp after_change(socket, {:error, :forbidden}), do: forbidden(socket)

  defp after_change(socket, {:error, _}),
    do: socket |> put_flash(:error, gettext("That could not be saved.")) |> load()

  defp after_change(socket, _ok), do: socket |> put_flash(:info, gettext("Done.")) |> load()

  defp forbidden(socket),
    do: put_flash(socket, :error, gettext("You are not allowed to do that."))

  defp load(socket) do
    scope = scope(socket)
    state = socket.assigns.state
    all = Webhooks.list_endpoints(scope)
    endpoints = matching(all, state)

    deliveries =
      for endpoint <- endpoints,
          delivery <- Webhooks.list_deliveries(scope, endpoint.id, 10),
          do: %{delivery: delivery, url: endpoint.url}

    # Newest first across every endpoint, unless a column says otherwise.
    deliveries =
      deliveries
      |> Enum.sort_by(& &1.delivery.inserted_at, {:desc, DateTime})
      |> ListParams.sort_rows(state.sort, %{
        "event" => & &1.delivery.event,
        "time" => & &1.delivery.inserted_at,
        "status" => & &1.delivery.status
      })

    assign(socket, endpoints: endpoints, deliveries: deliveries, total: length(all))
  end

  @doc false
  # The endpoints that match the search, in order.
  def matching(endpoints, state) do
    needle = String.downcase(state.q)

    endpoints
    |> Enum.filter(fn endpoint ->
      text = "#{endpoint.url} #{Enum.join(endpoint.events, " ")}"
      String.contains?(String.downcase(text), needle)
    end)
    |> ListParams.sort_rows(state.sort, %{"url" => & &1.url})
  end

  defp hooks_path(scope, query),
    do: ListParams.path(Workspaces.path(scope.workspace, "/webhooks"), query)

  defp blank, do: to_form(%{"url" => ""}, as: "endpoint")
  defp scope(socket), do: socket.assigns.current_scope

  defp variant("delivered"), do: "success"
  defp variant("failed"), do: "error"
  defp variant(_), do: "neutral"

  defp status(%{status: "delivered"}), do: gettext("Delivered")
  defp status(%{status: "failed"}), do: gettext("Failed")
  defp status(_), do: gettext("Waiting")
end
