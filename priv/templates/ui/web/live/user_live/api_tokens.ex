defmodule @@WEB_MODULE@@.UserLive.ApiTokens do
  @moduledoc """
  Personal API tokens (TK-01): create a named, scoped token, see it once, list
  the tokens you have, and revoke one. The raw value is shown only at creation.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.ApiTokens

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-2xl space-y-8">
        <.header>
          {gettext("Personal API tokens")}
          <:subtitle>
            {gettext("Tokens let scripts and tools act as you. Treat them like passwords.")}
          </:subtitle>
        </.header>

        <div :if={!@enabled} id="api_tokens_unavailable" class="text-sm">
          {gettext("API tokens are not available.")}
        </div>

        <div :if={@enabled} class="space-y-8">
          <div
            :if={@new_token}
            id="new_token"
            class="rounded-lg border border-success p-4 space-y-2"
          >
            <p class="text-sm font-semibold">
              {gettext("Copy your token now — you will not see it again.")}
            </p>
            <code id="new_token_value" phx-no-curly-interpolation class="block break-all text-sm">
              {@new_token}
            </code>
          </div>

          <.form for={@form} id="api_token_form" phx-submit="create" class="space-y-4">
            <.input field={@form[:name]} type="text" label={gettext("Name")} required />
            <.input
              field={@form[:scopes]}
              type="text"
              label={gettext("Scopes (space-separated, optional)")}
            />
            <.input
              field={@form[:expires_in_days]}
              type="number"
              label={gettext("Expires in days (optional)")}
            />
            <.button class="btn btn-primary">{gettext("Create token")}</.button>
          </.form>

          <div id="token_list" class="space-y-2">
            <p :if={@tokens == []} class="text-sm" id="no_tokens">
              {gettext("You have no tokens yet.")}
            </p>
            <div
              :for={token <- @tokens}
              id={"token-#{token.id}"}
              class="flex items-center justify-between border-b py-2 text-sm"
            >
              <span>
                {token.name || gettext("(unnamed)")}
                <span :if={token.scopes != []} class="opacity-70">· {Enum.join(token.scopes, " ")}</span>
              </span>
              <.link
                phx-click="revoke"
                phx-value-id={token.id}
                data-confirm={gettext("Revoke this token? Anything using it stops working.")}
                class="btn btn-sm btn-error btn-outline"
              >
                {gettext("Revoke")}
              </.link>
            </div>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(enabled: ApiTokens.enabled?(), new_token: nil)
     |> assign_tokens()
     |> assign_form()}
  end

  @impl true
  def handle_event("create", params, socket) do
    user = socket.assigns.current_scope.user

    attrs = %{
      name: params["name"],
      scopes: params["scopes"] |> to_string() |> String.split(),
      expires_in_days: params["expires_in_days"]
    }

    case ApiTokens.create_personal_token(user, attrs) do
      {:ok, {_token, raw}} ->
        {:noreply,
         socket
         |> assign(new_token: raw)
         |> assign_tokens()
         |> assign_form()}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, gettext("Could not create the token."))}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    ApiTokens.revoke_personal_token(socket.assigns.current_scope.user, id)
    {:noreply, socket |> assign(new_token: nil) |> assign_tokens()}
  end

  defp assign_tokens(socket) do
    tokens =
      if socket.assigns.enabled,
        do: ApiTokens.list_personal_tokens(socket.assigns.current_scope.user),
        else: []

    assign(socket, tokens: tokens)
  end

  defp assign_form(socket) do
    assign(socket, form: to_form(%{"name" => "", "scopes" => "", "expires_in_days" => ""}))
  end
end
