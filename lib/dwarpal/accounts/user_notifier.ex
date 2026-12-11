defmodule Dwarpal.Accounts.UserNotifier do
  @moduledoc """
  Builds account emails and hands them to the host app's mailer.

  Dwarpal does not deliver mail itself: it builds a `Swoosh.Email` and calls
  `deliver/1` on the module set as `config :dwarpal, :mailer`. Messages are
  plain text and in English for now.
  """

  import Swoosh.Email

  @doc "Asks a new user to verify their email address (ID-06)."
  def deliver_confirmation_instructions(user, url) do
    deliver(user.email, "Confirm your email address", """
    Hi #{greeting(user)},

    Please confirm your email address by visiting the link below:

    #{url}

    This link works once. If you did not create an account, ignore this message.
    """)
  end

  @doc "Sends a single-use sign-in link (ID-02)."
  def deliver_magic_link_instructions(user, url) do
    deliver(user.email, "Your sign-in link", """
    Hi #{greeting(user)},

    Use the link below to sign in:

    #{url}

    The link works once and expires soon. If you did not ask for it, ignore this message.
    """)
  end

  @doc "Sends a password reset link (ID-07)."
  def deliver_reset_password_instructions(user, url) do
    deliver(user.email, "Reset your password", """
    Hi #{greeting(user)},

    Reset your password by visiting the link below:

    #{url}

    If you did not ask for this, ignore this message. Your password stays the same.
    """)
  end

  @doc "Asks for confirmation at the new address of an email change (ID-08)."
  def deliver_change_email_instructions(user, new_email, url) do
    deliver(new_email, "Confirm your new email address", """
    Hi #{greeting(user)},

    Confirm this address as the new email for your account:

    #{url}

    If you did not ask for this change, ignore this message.
    """)
  end

  @doc "Tells the old address that an email change was requested (ID-08)."
  def deliver_change_email_notice(user, new_email) do
    deliver(user.email, "Email change requested", """
    Hi #{greeting(user)},

    Someone asked to change the email on your account to #{new_email}.
    The change only happens after that address is confirmed.

    If this was not you, change your password now.
    """)
  end

  @doc "Invites someone to a workspace (IN-01)."
  def deliver_invitation(email, workspace, inviter, url, expires_at) do
    who = if inviter, do: "#{greeting(inviter)} has", else: "You have been"
    by = if inviter, do: "", else: " by the workspace"

    deliver(email, "You are invited to #{workspace.name}", """
    Hi,

    #{who} invited#{by} you to join #{workspace.name}.

    Accept the invitation by visiting the link below:

    #{url}

    The invitation is for #{email} and expires on #{Calendar.strftime(expires_at, "%d %b %Y")}.
    If you were not expecting it, ignore this message.
    """)
  end

  @doc "Tells the user their password sign-in is paused after repeated failures (SE-02)."
  def deliver_lockout_notice(user, minutes) do
    deliver(user.email, "Password sign-in paused", """
    Hi #{greeting(user)},

    Someone entered the wrong password for your account several times, so signing in with
    a password is paused for #{minutes} minutes.

    If that was you, wait and try again, or sign in with an email link. If it was not you,
    reset your password so only you can sign in.
    """)
  end

  defp greeting(%{name: name}) when is_binary(name) and name != "", do: name
  defp greeting(%{email: email}), do: email

  defp deliver(recipient, subject, body) do
    mailer = Dwarpal.Config.get(:mailer) || raise_no_mailer()
    {from_name, from_address} = Dwarpal.Config.get([:email, :from])

    email =
      new()
      |> to(recipient)
      |> from({from_name, from_address})
      |> subject(subject)
      |> text_body(body)

    with {:ok, _metadata} <- mailer.deliver(email) do
      {:ok, email}
    end
  end

  defp raise_no_mailer do
    raise ArgumentError,
          "config :dwarpal, :mailer is not set, so Dwarpal cannot send email. " <>
            "Set :mailer and :email, :from."
  end
end
