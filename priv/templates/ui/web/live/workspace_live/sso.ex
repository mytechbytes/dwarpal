defmodule @@WEB_MODULE@@.WorkspaceLive.Sso do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Sso
  alias Dwarpal.Workspaces.SsoConnection

  on_mount(
    {Dwarpal.Auth.LiveHooks, {:require_recent_auth, events: ~w(save delete), builtin: true}}
  )

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.settings_shell scope={@current_scope} active={:sso}>
        <div class="mx-auto max-w-xl space-y-6">
          <.header>
            {gettext("Single sign-on")}
            <:subtitle>
              {gettext("Let your team sign in through your identity provider (OIDC).")}
            </:subtitle>
          </.header>

          <.alert :if={not @feature_enabled?} kind="warning" id="sso_unavailable">
            {gettext("SSO is not switched on for this application.")}
          </.alert>

          <.alert :if={@feature_enabled? and @verified_domains == []} kind="info" id="sso_no_domains">
            {gettext("Verify an email domain first, under Domains, so SSO knows who to route.")}
          </.alert>

          <p :if={@verified_domains != []} class="text-sm text-ink-muted" id="sso_domains">
            {gettext("Covers:")} {Enum.join(@verified_domains, ", ")}
          </p>

          <.form
            :if={@feature_enabled?}
            for={@form}
            id="sso_form"
            phx-change="validate"
            phx-submit="save"
          >
            <div class="space-y-4">
              <.input
                field={@form[:discovery_url]}
                type="url"
                label={gettext("Issuer / discovery URL")}
                placeholder="https://login.example.com"
              />
              <.input field={@form[:client_id]} type="text" label={gettext("Client ID")} />
              <.input
                field={@form[:secret]}
                type="password"
                label={gettext("Client secret")}
                placeholder={if @configured?, do: gettext("Leave blank to keep the current secret")}
              />
              <.input field={@form[:enabled]} type="checkbox" label={gettext("Enable SSO sign-in")} />
              <.input
                field={@form[:enforced]}
                type="checkbox"
                label={gettext("Require SSO (block password, magic link and social sign-in)")}
              />
              <.input
                field={@form[:trust_two_factor]}
                type="checkbox"
                label={gettext("Trust the provider's two-factor (do not ask for a code here)")}
              />
            </div>

            <div class="mt-4 flex gap-2">
              <.button phx-disable-with={gettext("Saving...")} variant="primary">
                {gettext("Save")}
              </.button>
            </div>
          </.form>

          <%!-- Outside the form so the click fires the event without submitting it. --%>
          <.button
            :if={@feature_enabled? and @configured?}
            phx-click="delete"
            variant="danger-soft"
            id="sso_delete"
            data-confirm={gettext("Remove this SSO connection?")}
          >
            {gettext("Remove SSO")}
          </.button>
        </div>
      </.settings_shell>
    </Layouts.app>
    """
  end

  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "settings:edit"}})

  def mount(_params, _session, socket) do
    {:ok, load(socket)}
  end

  def handle_event("validate", %{"sso" => params}, socket) do
    {:noreply, assign(socket, form: to_form(params, as: :sso))}
  end

  def handle_event("save", %{"sso" => params}, socket) do
    case Sso.configure(socket.assigns.current_scope, atomize(params)) do
      {:ok, _connection} ->
        {:noreply, socket |> put_flash(:info, gettext("SSO saved.")) |> load()}

      {:error, :no_encryption} ->
        {:noreply,
         put_flash(socket, :error, gettext("Set an encryption key before configuring SSO."))}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, gettext("You are not allowed to do that."))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, as: :sso, action: :validate))}
    end
  end

  def handle_event("delete", _params, socket) do
    Sso.delete(socket.assigns.current_scope)
    {:noreply, socket |> put_flash(:info, gettext("SSO removed.")) |> load()}
  end

  defp load(socket) do
    scope = socket.assigns.current_scope
    connection = Sso.get(scope)

    socket
    |> assign(
      feature_enabled?: Sso.enabled?(),
      configured?: connection != nil,
      verified_domains: Sso.verified_domains(scope),
      form: to_form(connection_params(connection), as: :sso)
    )
  end

  defp connection_params(nil),
    do: %{"enabled" => false, "enforced" => false, "trust_two_factor" => true}

  defp connection_params(%SsoConnection{} = c),
    do: %{
      "discovery_url" => c.discovery_url,
      "client_id" => c.client_id,
      "enabled" => c.enabled,
      "enforced" => c.enforced,
      "trust_two_factor" => c.trust_two_factor
    }

  defp atomize(params) do
    for {k, v} <- params, into: %{}, do: {String.to_existing_atom(k), v}
  end
end
