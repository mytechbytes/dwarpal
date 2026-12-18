defmodule @@WEB_MODULE@@.WorkspaceLive.Invitations do
  use @@WEB_MODULE@@, :live_view

  # Needs members:manage; a user demoted while the page is open is sent away.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "members:manage"}})

  alias Dwarpal.{Invitations, Permissions, Plans, Workspaces}
  alias Dwarpal.Invitations.Invitation

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Invitations")}
        <:subtitle>{gettext("Invite people by email. The link works for 7 days.")}</:subtitle>
        <:actions>
          <span id="seat_usage" class="mr-4 self-center text-sm text-ink-muted">
            <%= case @seats do %>
              <% {used, nil} -> %>
                {gettext("%{used} seats used", used: used)}
              <% {used, limit} -> %>
                {gettext("%{used} / %{limit} seats", used: used, limit: limit)}
            <% end %>
          </span>
          <.link
            navigate={Workspaces.path(@current_scope.workspace, "/members")}
            class={button_class(nil)}
          >
            {gettext("Members")}
          </.link>
        </:actions>
      </.header>

      <form id="invite_form" phx-submit="invite" class="mb-8 space-y-3">
        <.input name="email" value={@email} type="email" label={gettext("Email")} required />
        <div>
          <span class={label_class()}>{gettext("Roles")}</span>
          <label :for={role <- @roles} class="mr-4 inline-flex items-center gap-2">
            <input
              type="checkbox"
              name="roles[]"
              value={role.name}
              checked={role.name == "member"}
              disabled={not role.grantable?}
              class="size-[18px] rounded-[4px] accent-primary"
            />
            {role.name}
          </label>
        </div>
        <.button phx-disable-with={gettext("Sending...")} variant="primary">
          {gettext("Send invitation")}
        </.button>
      </form>

      <details class="mb-8">
        <summary class="cursor-pointer font-semibold">{gettext("Invite many from CSV")}</summary>
        <form id="bulk_invite_form" phx-submit="bulk_invite" class="mt-3 space-y-3">
          <p class="text-sm text-ink-muted">
            {gettext("One per line: email first, then roles. For example")}
            <code phx-no-curly-interpolation>alice@example.com,member</code>
          </p>
          <textarea
            name="csv"
            rows="5"
            class={[control_class(), "!h-auto py-2 font-mono"]}
            placeholder="alice@example.com,member&#10;bob@example.com,manager,viewer"
          ></textarea>
          <.button phx-disable-with={gettext("Sending...")}>
            {gettext("Send bulk invitations")}
          </.button>
        </form>

        <div :if={@bulk_report} id="bulk_report" class="mt-3 rounded-card border border-line p-3">
          <p id="bulk_sent" class="font-semibold">
            {gettext("Sent %{n} invitation(s).", n: @bulk_report.sent)}
          </p>
          <ul :if={@bulk_report.failed != []} id="bulk_failures" class="mt-1 text-sm text-danger">
            <li :for={f <- @bulk_report.failed}>
              {gettext("Line %{line}: %{email} — %{reason}",
                line: f.line,
                email: f.email,
                reason: message(f.reason)
              )}
            </li>
          </ul>
        </div>
      </details>

      <p :if={@invitations == []} id="no_invitations" class="text-ink-muted">
        {gettext("No open invitations.")}
      </p>

      <ul class="space-y-2">
        <li
          :for={invitation <- @invitations}
          id={"invitation_#{invitation.id}"}
          class="flex items-center justify-between rounded-card border border-line p-4"
        >
          <div>
            <p class="font-semibold">{invitation.email}</p>
            <p class="text-sm text-ink-muted">
              {Enum.join(invitation.roles, ", ")} &middot;
              <.badge variant={if status(invitation) == :expired, do: "warning", else: "neutral"}>
                {status_label(status(invitation))}
              </.badge>
            </p>
          </div>
          <div class="flex gap-2">
            <button phx-click="resend" phx-value-id={invitation.id} class={button_class(nil, "sm")}>
              {gettext("Resend")}
            </button>
            <button
              phx-click="revoke"
              phx-value-id={invitation.id}
              data-confirm={gettext("Cancel the invitation for %{email}?", email: invitation.email)}
              class={button_class("danger-soft", "sm")}
            >
              {gettext("Revoke")}
            </button>
          </div>
        </li>
      </ul>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    roles =
      for name <- Permissions.role_names() do
        %{
          name: name,
          grantable?: Permissions.subset?(Permissions.for_roles([name]), scope.permissions)
        }
      end

    {:ok, socket |> assign(roles: roles, email: "", bulk_report: nil) |> load()}
  end

  def handle_event("invite", %{"email" => email} = params, socket) do
    case Invitations.invite(
           socket.assigns.current_scope,
           email,
           params["roles"] || [],
           &invite_url/1
         ) do
      {:ok, _invitation} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Invitation sent to %{email}.", email: String.trim(email)))
         |> assign(email: "")
         |> load()}

      {:error, reason} ->
        {:noreply, socket |> assign(email: email) |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("bulk_invite", %{"csv" => csv}, socket) do
    case Invitations.bulk_invite(socket.assigns.current_scope, csv, &invite_url/1) do
      {:ok, results} ->
        sent = Enum.count(results, &match?({:ok, _}, &1.result))

        failed =
          for %{line: line, email: email, result: {:error, reason}} <- results,
              do: %{line: line, email: email, reason: reason}

        {:noreply, socket |> assign(bulk_report: %{sent: sent, failed: failed}) |> load()}

      {:error, reason} ->
        {:noreply, socket |> assign(bulk_report: nil) |> put_flash(:error, bulk_message(reason))}
    end
  end

  def handle_event("resend", %{"id" => id}, socket) do
    case Invitations.resend(socket.assigns.current_scope, id, &invite_url/1) do
      {:ok, invitation} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext("Invitation sent again to %{email}.", email: invitation.email)
         )
         |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    case Invitations.revoke(socket.assigns.current_scope, id) do
      {:ok, _invitation} ->
        {:noreply, socket |> put_flash(:info, gettext("Invitation cancelled.")) |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  defp load(socket) do
    scope = socket.assigns.current_scope
    socket = assign(socket, seats: Plans.seat_usage(scope))

    case Invitations.list(scope) do
      {:ok, invitations} -> assign(socket, invitations: invitations)
      {:error, _} -> assign(socket, invitations: [])
    end
  end

  defp status(invitation), do: Invitation.status(invitation)

  defp status_label(:pending), do: gettext("pending")
  defp status_label(:expired), do: gettext("expired")
  defp status_label(other), do: to_string(other)

  defp invite_url(token), do: url(~p"/invitations/#{token}")

  defp message(:invalid_email), do: gettext("Enter a valid email address.")
  defp message(:already_member), do: gettext("That person is already in this workspace.")
  defp message(:roles_required), do: gettext("Pick at least one role.")
  defp message(:unknown_role), do: gettext("Unknown role.")
  defp message(:duplicate), do: gettext("A duplicate of an earlier row.")
  defp message(:forbidden), do: gettext("You cannot invite with those roles.")
  defp message(:not_found), do: gettext("That invitation is no longer open.")

  defp message(:seat_limit),
    do: gettext("This workspace has no seats left on its plan. Remove a member or upgrade.")

  defp message({:rate_limited, seconds}),
    do:
      gettext("You are sending invitations too fast. Try again in %{seconds} seconds.",
        seconds: seconds
      )

  defp message({:delivery_failed, _}), do: gettext("The email could not be sent. Try Resend.")
  defp message(_), do: gettext("That did not work.")

  defp bulk_message(:no_rows), do: gettext("Add at least one row.")

  defp bulk_message({:too_many_rows, max}),
    do: gettext("Too many rows. The most allowed is %{max}.", max: max)

  defp bulk_message(other), do: message(other)
end
