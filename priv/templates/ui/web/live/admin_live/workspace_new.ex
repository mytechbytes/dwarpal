defmodule @@WEB_MODULE@@.AdminLive.WorkspaceNew do
  @moduledoc """
  Creating a workspace for someone who already has an account. Needs
  `platform_workspaces:manage`.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Admin
  alias @@WEB_MODULE@@.AppShell

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_workspaces:manage"}})

  @impl true
  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("New workspace")}
        <:subtitle>{gettext("The owner needs a confirmed account already.")}</:subtitle>
      </.header>

      <.card class="max-w-2xl">
        <.form for={@form} id="workspace_form" phx-submit="create" class="space-y-3">
          <.input field={@form[:owner]} type="email" label={gettext("Owner's email")} required />
          <.input field={@form[:name]} label={gettext("Name")} required />
          <.input field={@form[:slug]} label={gettext("Workspace address")} />
          <.button variant="primary">{gettext("Create")}</.button>
        </.form>
      </.card>
    </AppShell.admin>
    """
  end

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, assign(socket, page_title: gettext("New workspace"), form: owner_form(%{}))}

  @impl true
  def handle_event("create", %{"workspace" => params}, socket) do
    attrs = params |> Map.take(["name", "slug"]) |> Enum.reject(&match?({_, ""}, &1)) |> Map.new()

    case Admin.create_workspace(socket.assigns.current_scope, params["owner"], attrs) do
      {:ok, workspace} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Workspace created."))
         |> push_navigate(to: Admin.path("/workspaces/#{workspace.id}"))}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, error(reason)) |> assign(form: owner_form(params))}
    end
  end

  defp owner_form(params), do: to_form(params, as: :workspace)

  defp error(:user_not_found), do: gettext("No account has that email address.")
  defp error(:unconfirmed), do: gettext("That person has not confirmed their email address.")
  defp error(:forbidden), do: gettext("You are not allowed to do that.")

  defp error(%Ecto.Changeset{}),
    do: gettext("That name or address cannot be used. Try another.")
end
