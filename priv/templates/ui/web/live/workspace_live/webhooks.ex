defmodule @@WEB_MODULE@@.WorkspaceLive.Webhooks do
  use @@WEB_MODULE@@, :live_view

  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "webhooks:manage"}})

  alias Dwarpal.Webhooks

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="space-y-5">
        <.header>
          {gettext("Webhooks")}
          <:subtitle>{gettext("Send events in this workspace to your own servers.")}</:subtitle>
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

        <p :if={@endpoints == []} id="no_endpoints" class="text-sm text-ink-faint">
          {gettext("No endpoints yet.")}
        </p>

        <section
          :for={{endpoint, deliveries} <- @endpoints}
          id={"endpoint_#{endpoint.id}"}
          class="space-y-3 rounded-card border border-line bg-surface p-4 shadow-card"
        >
          <div class="flex flex-wrap items-center justify-between gap-2">
            <div class="min-w-0">
              <p class="break-all font-medium">{endpoint.url}</p>
              <p class="text-xs text-ink-faint">{Enum.join(endpoint.events, ", ")}</p>
            </div>
            <.badge :if={!endpoint.enabled} variant="warning">{gettext("Switched off")}</.badge>
          </div>

          <div class="flex flex-wrap gap-2">
            <.button size="sm" phx-click="test" phx-value-id={endpoint.id} id={"test_#{endpoint.id}"}>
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

          <ul :if={deliveries != []} class="divide-y divide-line text-sm">
            <li
              :for={delivery <- deliveries}
              id={"delivery_#{delivery.id}"}
              class="flex flex-wrap items-center justify-between gap-2 py-2"
            >
              <span class="min-w-0">
                <span class="font-medium">{delivery.event}</span>
                <span class="text-ink-muted">
                  <.local_time
                    id={"delivery_time_#{delivery.id}"}
                    at={delivery.inserted_at}
                    zone={Dwarpal.TimeZones.for_scope(@current_scope)}
                    locale={@current_scope.user.locale}
                  />
                </span>
              </span>
              <span class="flex items-center gap-2">
                <.badge variant={variant(delivery.status)}>{status(delivery)}</.badge>
                <.button
                  size="sm"
                  phx-click="resend"
                  phx-value-id={delivery.id}
                  id={"resend_#{delivery.id}"}
                >
                  {gettext("Resend")}
                </.button>
              </span>
            </li>
          </ul>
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
     )
     |> load()}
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
    enabled? = Enum.any?(socket.assigns.endpoints, fn {e, _} -> e.id == id and e.enabled end)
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

    endpoints =
      for endpoint <- Webhooks.list_endpoints(scope),
          do: {endpoint, Webhooks.list_deliveries(scope, endpoint.id, 10)}

    assign(socket, endpoints: endpoints)
  end

  defp blank, do: to_form(%{"url" => ""}, as: "endpoint")
  defp scope(socket), do: socket.assigns.current_scope

  defp variant("delivered"), do: "success"
  defp variant("failed"), do: "error"
  defp variant(_), do: "neutral"

  defp status(%{status: "delivered"}), do: gettext("Delivered")
  defp status(%{status: "failed"}), do: gettext("Failed")
  defp status(_), do: gettext("Waiting")
end
