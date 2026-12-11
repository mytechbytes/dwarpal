defmodule HostAppWeb.WorkspaceLive.Invitations do
  use HostAppWeb, :live_view

  # Needs members:manage; a user demoted while the page is open is sent away.
  on_mount {Dwarpal.Auth.LiveHooks, {:require_permission, "members:manage"}}

  alias Dwarpal.{Invitations, Permissions, Workspaces}
  alias Dwarpal.Invitations.Invitation

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        Invitations
        <:subtitle>Invite people by email. The link works for 7 days.</:subtitle>
        <:actions>
          <.link navigate={Workspaces.path(@current_scope.workspace, "/members")} class="btn btn-soft">
            Members
          </.link>
        </:actions>
      </.header>

      <form id="invite_form" phx-submit="invite" class="mb-8 space-y-3">
        <.input name="email" value={@email} type="email" label="Email" required />
        <div>
          <span class="label">Roles</span>
          <label :for={role <- @roles} class="mr-4 inline-flex items-center gap-2">
            <input
              type="checkbox"
              name="roles[]"
              value={role.name}
              checked={role.name == "member"}
              disabled={not role.grantable?}
              class="checkbox checkbox-sm"
            />
            {role.name}
          </label>
        </div>
        <.button phx-disable-with="Sending..." class="btn btn-primary">Send invitation</.button>
      </form>

      <p :if={@invitations == []} id="no_invitations" class="text-base-content/70">
        No open invitations.
      </p>

      <ul class="space-y-2">
        <li
          :for={invitation <- @invitations}
          id={"invitation_#{invitation.id}"}
          class="flex items-center justify-between rounded-box border border-base-300 p-4"
        >
          <div>
            <p class="font-semibold">{invitation.email}</p>
            <p class="text-sm text-base-content/70">
              {Enum.join(invitation.roles, ", ")} &middot;
              <span class={["badge badge-sm", status(invitation) == :expired && "badge-warning"]}>
                {status(invitation)}
              </span>
            </p>
          </div>
          <div class="flex gap-2">
            <button phx-click="resend" phx-value-id={invitation.id} class="btn btn-sm btn-soft">
              Resend
            </button>
            <button
              phx-click="revoke"
              phx-value-id={invitation.id}
              data-confirm={"Cancel the invitation for #{invitation.email}?"}
              class="btn btn-sm btn-soft btn-error"
            >
              Revoke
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

    {:ok, socket |> assign(roles: roles, email: "") |> load()}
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
         |> put_flash(:info, "Invitation sent to #{String.trim(email)}.")
         |> assign(email: "")
         |> load()}

      {:error, reason} ->
        {:noreply, socket |> assign(email: email) |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("resend", %{"id" => id}, socket) do
    case Invitations.resend(socket.assigns.current_scope, id, &invite_url/1) do
      {:ok, invitation} ->
        {:noreply,
         socket |> put_flash(:info, "Invitation sent again to #{invitation.email}.") |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    case Invitations.revoke(socket.assigns.current_scope, id) do
      {:ok, _invitation} ->
        {:noreply, socket |> put_flash(:info, "Invitation cancelled.") |> load()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, message(reason)) |> load()}
    end
  end

  defp load(socket) do
    case Invitations.list(socket.assigns.current_scope) do
      {:ok, invitations} -> assign(socket, invitations: invitations)
      {:error, _} -> assign(socket, invitations: [])
    end
  end

  defp status(invitation), do: Invitation.status(invitation)

  defp invite_url(token), do: url(~p"/invitations/#{token}")

  defp message(:invalid_email), do: "Enter a valid email address."
  defp message(:already_member), do: "That person is already in this workspace."
  defp message(:roles_required), do: "Pick at least one role."
  defp message(:forbidden), do: "You cannot invite with those roles."
  defp message(:not_found), do: "That invitation is no longer open."

  defp message({:rate_limited, seconds}),
    do: "You are sending invitations too fast. Try again in #{seconds} seconds."

  defp message({:delivery_failed, _}), do: "The email could not be sent. Try Resend."
  defp message(_), do: "That did not work."
end
