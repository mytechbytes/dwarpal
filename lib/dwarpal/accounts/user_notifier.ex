defmodule Dwarpal.Accounts.UserNotifier do
  @moduledoc """
  Builds account emails and hands them to the host app's mailer.

  Dwarpal does not deliver mail itself: it builds a `Swoosh.Email` and calls
  `deliver/1` on the module set as `config :dwarpal, :mailer`. The wording comes
  from `config :dwarpal, email: [templates: ...]` (see `Dwarpal.Email.Templates`)
  and is in the recipient's language.
  """

  import Swoosh.Email

  @doc "Asks a new user to verify their email address (ID-06)."
  def deliver_confirmation_instructions(user, url),
    do: deliver(user.email, :confirmation, user, %{url: url})

  @doc "Sends a single-use sign-in link (ID-02)."
  def deliver_magic_link_instructions(user, url),
    do: deliver(user.email, :magic_link, user, %{url: url})

  @doc "Sends a password reset link (ID-07)."
  def deliver_reset_password_instructions(user, url),
    do: deliver(user.email, :reset_password, user, %{url: url})

  @doc "Asks for confirmation at the new address of an email change (ID-08)."
  def deliver_change_email_instructions(user, new_email, url),
    do: deliver(new_email, :change_email_instructions, user, %{url: url})

  @doc "Tells the old address that an email change was requested (ID-08)."
  def deliver_change_email_notice(user, new_email),
    do: deliver(user.email, :change_email_notice, user, %{new_email: new_email})

  @doc """
  Invites someone to a workspace (IN-01). The recipient has no account yet, so
  the email is in the inviter's language, or the default one.
  """
  def deliver_invitation(email, workspace, inviter, url, expires_at) do
    deliver(email, :invitation, inviter, %{
      url: url,
      workspace: workspace.name,
      social_links: social_links(workspace),
      inviter: inviter && greeting(inviter),
      expires_at: expires_at
    })
  end

  # A caller may name the workspace with a plain map, which has no links.
  defp social_links(%Dwarpal.Workspaces.Workspace{} = workspace),
    do: Dwarpal.SocialLinks.get(workspace)

  defp social_links(_workspace), do: Dwarpal.SocialLinks.get()

  @doc "Tells the user their password sign-in is paused after repeated failures (SE-02)."
  def deliver_lockout_notice(user, minutes),
    do: deliver(user.email, :lockout, user, %{minutes: minutes})

  @doc "Tells the user about a sign-in from a device not seen before (SE-04)."
  def deliver_new_device_notice(user, %{} = details),
    do: deliver(user.email, :new_device, user, Map.take(details, [:device, :ip]))

  @doc "Tells the user their password was changed or reset (SE-04)."
  def deliver_password_changed_notice(user),
    do: deliver(user.email, :password_changed, user, %{})

  @doc "Emails a one-time link to confirm it is them (SE-14)."
  def deliver_reauth_instructions(user, url),
    do: deliver(user.email, :reauth, user, %{url: url})

  @doc "Emails one in-app notification (NT-05)."
  def deliver_notification(user, notification) do
    url = absolute_url(Dwarpal.Notifications.link(notification))

    deliver(user.email, :notification, user, %{
      title: notification.title,
      body: notification.body,
      url: url
    })
  end

  # A path is made a full address with the endpoint's `url/0`.
  defp absolute_url("/" <> _ = path) do
    endpoint = Dwarpal.Config.get(:endpoint)

    if endpoint && Code.ensure_loaded?(endpoint) && function_exported?(endpoint, :url, 0),
      do: String.trim_trailing(endpoint.url(), "/") <> path,
      else: path
  end

  defp absolute_url(other), do: other

  defp greeting(%{name: name}) when is_binary(name) and name != "", do: name
  defp greeting(%{email: email}), do: email

  # The wording comes from the configured templates module, in the language
  # of `person` (whose locale is saved), so the host can replace it.
  # Someone added without an address has nowhere to send to.
  defp deliver(nil, _kind, _person, _assigns), do: {:ok, :no_address}

  defp deliver(recipient, kind, person, assigns) do
    templates = Dwarpal.Config.get([:email, :templates])

    assigns =
      Map.merge(assigns, %{
        email: recipient,
        locale: person && Map.get(person, :locale),
        name: person && greeting(person)
      })

    {subject, text, html} = compose(templates, kind, assigns)
    send_email(recipient, subject, text, html, kind, assigns)
  end

  @doc false
  def compose(templates \\ Dwarpal.Config.get([:email, :templates]), kind, assigns),
    do: templates |> render(kind, assigns) |> normalize() |> with_html(assigns)

  @doc false
  def deliver_test(email, kind, person, assigns), do: deliver(email, kind, person, assigns)

  # A templates module written before a kind was added has no clause for it;
  # the built-in wording is sent instead of nothing.
  defp render(templates, kind, assigns) do
    templates.render(kind, assigns)
  rescue
    error in FunctionClauseError ->
      if error.module != templates or templates == Dwarpal.Email.Default,
        do: reraise(error, __STACKTRACE__)

      require Logger

      Logger.warning(
        "Dwarpal: #{inspect(templates)} has no wording for #{inspect(kind)}; " <>
          "sending the built-in message."
      )

      Dwarpal.Email.Default.render(kind, assigns)
  end

  defp normalize({subject, text}), do: {subject, text, nil}
  defp normalize({_subject, _text, _html} = rendered), do: rendered

  defp with_html({subject, text, nil}, assigns) do
    if Dwarpal.Config.get([:email, :html]),
      do: {subject, text, Dwarpal.Email.HTML.render(subject, text, assigns)},
      else: {subject, text, nil}
  end

  defp with_html(rendered, _assigns), do: rendered

  defp send_email(recipient, subject, text, html, kind, assigns) do
    mailer = Dwarpal.Config.get(:mailer) || raise_no_mailer()
    {from_name, from_address} = Dwarpal.Config.get([:email, :from])

    email =
      new()
      |> to(recipient)
      |> from({from_name, from_address})
      |> subject(subject)
      |> text_body(text)

    email = if html, do: html_body(email, html), else: email
    email = apply_hook(email, kind, assigns)

    with {:ok, _metadata} <- mailer.deliver(email) do
      {:ok, email}
    end
  end

  defp apply_hook(email, kind, assigns) do
    case Dwarpal.Config.get([:email, :hook]) do
      nil -> email
      hook -> hook.prepare(email, kind, assigns)
    end
  end

  defp raise_no_mailer do
    raise ArgumentError,
          "config :dwarpal, :mailer is not set, so Dwarpal cannot send email. " <>
            "Set :mailer and :email, :from."
  end
end
