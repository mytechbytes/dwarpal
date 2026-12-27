defmodule @@WEB_MODULE@@.AdminLive.Email do
  @moduledoc """
  Who emails come from, a preview of each, and a test message to yourself. Needs
  `platform_settings:manage`.
  """
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Admin
  alias Dwarpal.Email.Templates
  alias @@WEB_MODULE@@.AppShell

  on_mount({Dwarpal.Auth.LiveHooks, {:require_platform_permission, "platform_settings:manage"}})

  @impl true
  def render(assigns) do
    ~H"""
    <AppShell.admin flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Email")}
        <:subtitle>{gettext("A preview of every message, with made-up details.")}</:subtitle>
      </.header>

      <.card id="email_preview">
        <:title>{gettext("Preview")}</:title>
        <p :if={@from} class="text-sm text-ink-muted">{gettext("From")}: {@from}</p>
        <nav aria-label={gettext("Email templates")} class="flex flex-wrap gap-2">
          <.link
            :for={kind <- Templates.kinds()}
            patch={email_path(kind)}
            id={"template_#{kind}"}
            aria-current={kind == @kind && "page"}
            class={button_class(if(kind == @kind, do: "primary", else: "secondary"), "sm")}
          >
            {label(kind)}
          </.link>
        </nav>
        <p class="text-sm">
          <span class="text-ink-muted">{gettext("Subject:")}</span>
          <span id="preview_subject" class="font-semibold">{@subject}</span>
        </p>
        <iframe
          :if={@html}
          id="preview_frame"
          title={gettext("Preview")}
          sandbox=""
          srcdoc={@html}
          class="h-[560px] w-full rounded-card border border-line bg-white"
        ></iframe>
        <pre
          id="preview_text"
          class="whitespace-pre-wrap break-words rounded-card bg-surface-muted p-4 text-sm"
        >{@text}</pre>
        <.button id="send_test_email" phx-click="send_test" phx-disable-with={gettext("Sending...")}>
          {gettext("Send this to %{email}", email: @current_scope.user.email)}
        </.button>
      </.card>
    </AppShell.admin>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    from =
      case Dwarpal.Config.get([:email, :from]) do
        {name, address} -> "#{name} <#{address}>"
        _ -> nil
      end

    {:ok, assign(socket, page_title: gettext("Email"), from: from)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    kinds = Templates.kinds()
    kind = Enum.find(kinds, hd(kinds), &(Atom.to_string(&1) == params["template"]))
    {subject, text, html} = Templates.preview(kind, socket.assigns.current_scope.user.locale)

    {:noreply, assign(socket, kind: kind, subject: subject, text: text, html: html)}
  end

  @impl true
  def handle_event("send_test", _params, socket) do
    case Admin.send_test_email(socket.assigns.current_scope, socket.assigns.kind) do
      :ok ->
        {:noreply, put_flash(socket, :info, gettext("Test email sent."))}

      {:error, {:rate_limited, _}} ->
        {:noreply,
         put_flash(socket, :error, gettext("Too many messages. Please try again later."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("The email could not be sent."))}
    end
  end

  defp email_path(kind), do: Admin.path("/email") <> "?template=#{kind}"

  defp label(:confirmation), do: gettext("Confirm email")
  defp label(:magic_link), do: gettext("Sign-in link")
  defp label(:reset_password), do: gettext("Reset password")
  defp label(:change_email_instructions), do: gettext("New email")
  defp label(:change_email_notice), do: gettext("Email change notice")
  defp label(:invitation), do: gettext("Invitation")
  defp label(:lockout), do: gettext("Lockout")
  defp label(:new_device), do: gettext("New device")
  defp label(:password_changed), do: gettext("Password changed")
  defp label(:notification), do: gettext("Notification")
  defp label(:reauth), do: gettext("Confirm it is you")
end
