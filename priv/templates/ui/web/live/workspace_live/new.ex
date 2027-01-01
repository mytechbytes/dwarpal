defmodule @@WEB_MODULE@@.WorkspaceLive.New do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.{Accounts, Workspaces}

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Create a workspace")}
        <:subtitle>{gettext("A workspace holds your data and your team.")}</:subtitle>
      </.header>

      <.alert :if={!@confirmed?} kind="warning" id="unconfirmed_notice">
        {gettext("Confirm your email address before creating a workspace.")}
        <.link navigate={~p"/users/confirm"} class="underline">
          {gettext("Resend the confirmation email")}
        </.link>
      </.alert>

      <.form
        :if={@confirmed?}
        for={@form}
        id="workspace_form"
        phx-change="validate"
        phx-submit="save"
      >
        <.input
          field={@form[:name]}
          type="text"
          label={gettext("Name")}
          required
          phx-mounted={JS.focus()}
        />
        <.input field={@form[:slug]} type="text" label={gettext("URL name")} required />
        <p class="mb-4 text-sm text-ink-muted">
          {gettext("Your workspace will live at %{path}",
            path: Workspaces.link(@form[:slug].value || "your-name")
          )}
        </p>
        <.button phx-disable-with={gettext("Creating...")} variant="primary">
          {gettext("Create workspace")}
        </.button>
      </.form>
    </Layouts.app>
    """
  end

  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user

    # A dedicated instance (WS-15) serves one workspace; creation is off.
    if Workspaces.dedicated?() do
      {:ok, push_navigate(socket, to: Workspaces.path(Workspaces.dedicated()))}
    else
      {:ok,
       socket
       |> assign(confirmed?: Accounts.confirmed?(user), slug_edited?: false)
       |> assign_form(Workspaces.change_new_workspace())}
    end
  end

  def handle_event("validate", %{"workspace" => params} = event, socket) do
    # Until the slug is typed by hand, it follows the name.
    slug_edited? = socket.assigns.slug_edited? or event["_target"] == ["workspace", "slug"]

    params =
      if slug_edited?,
        do: params,
        else: Map.put(params, "slug", Workspaces.suggest_slug(params["name"] || ""))

    changeset = params |> Workspaces.change_new_workspace() |> Map.put(:action, :validate)
    {:noreply, socket |> assign(slug_edited?: slug_edited?) |> assign_form(changeset)}
  end

  def handle_event("save", %{"workspace" => params}, socket) do
    user = socket.assigns.current_scope.user

    case Workspaces.create_workspace(user, params) do
      {:ok, workspace} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Workspace created."))
         |> Dwarpal.Workspaces.Destination.navigate(Workspaces.link(workspace))}

      {:error, :unconfirmed} ->
        {:noreply, put_flash(socket, :error, gettext("Confirm your email address first."))}

      {:error, changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  defp assign_form(socket, changeset),
    do: assign(socket, form: to_form(changeset, as: "workspace"))
end
