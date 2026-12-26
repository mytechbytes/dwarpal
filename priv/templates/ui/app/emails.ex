defmodule @@APP_MODULE@@.Emails do
  @moduledoc """
  The wording of the emails Dwarpal sends, translated through your Gettext
  backend into the recipient's language (English and Hindi). Edit it freely;
  see `Dwarpal.Email.Templates` for the kinds and their assigns.
  """
  @behaviour Dwarpal.Email.Templates

  use Gettext, backend: @@WEB_MODULE@@.Gettext

  @impl true
  def render(kind, assigns) do
    Dwarpal.Locale.with_locale(assigns[:locale], fn -> build(kind, assigns) end)
  end

  defp build(:confirmation, a) do
    {dgettext("emails", "Confirm your email address"),
     body([
       hi(a),
       dgettext("emails", "Please confirm your email address by visiting the link below:"),
       a.url,
       dgettext(
         "emails",
         "This link works once. If you did not create an account, ignore this message."
       )
     ])}
  end

  defp build(:magic_link, a) do
    {dgettext("emails", "Your sign-in link"),
     body([
       hi(a),
       dgettext("emails", "Use the link below to sign in:"),
       a.url,
       dgettext(
         "emails",
         "The link works once and expires soon. If you did not ask for it, ignore this message."
       )
     ])}
  end

  defp build(:reset_password, a) do
    {dgettext("emails", "Reset your password"),
     body([
       hi(a),
       dgettext("emails", "Reset your password by visiting the link below:"),
       a.url,
       dgettext(
         "emails",
         "If you did not ask for this, ignore this message. Your password stays the same."
       )
     ])}
  end

  defp build(:change_email_instructions, a) do
    {dgettext("emails", "Confirm your new email address"),
     body([
       hi(a),
       dgettext("emails", "Confirm this address as the new email for your account:"),
       a.url,
       dgettext("emails", "If you did not ask for this change, ignore this message.")
     ])}
  end

  defp build(:change_email_notice, a) do
    {dgettext("emails", "Email change requested"),
     body([
       hi(a),
       dgettext("emails", "Someone asked to change the email on your account to %{email}.",
         email: a.new_email
       ) <>
         "\n" <>
         dgettext("emails", "The change only happens after that address is confirmed."),
       dgettext("emails", "If this was not you, change your password now.")
     ])}
  end

  defp build(:invitation, a) do
    intro =
      if a.inviter,
        do:
          dgettext("emails", "%{inviter} has invited you to join %{workspace}.",
            inviter: a.inviter,
            workspace: a.workspace
          ),
        else:
          dgettext("emails", "You have been invited by the workspace to join %{workspace}.",
            workspace: a.workspace
          )

    {dgettext("emails", "You are invited to %{workspace}", workspace: a.workspace),
     body([
       dgettext("emails", "Hi,"),
       intro,
       dgettext("emails", "Accept the invitation by visiting the link below:"),
       a.url,
       dgettext("emails", "The invitation is for %{email} and expires on %{date}.",
         email: a.email,
         date: Calendar.strftime(a.expires_at, "%d %b %Y")
       ) <>
         "\n" <>
         dgettext("emails", "If you were not expecting it, ignore this message.")
     ])}
  end

  defp build(:lockout, a) do
    {dgettext("emails", "Password sign-in paused"),
     body([
       hi(a),
       dgettext(
         "emails",
         "Someone entered the wrong password for your account several times, so signing in with a password is paused for %{minutes} minutes.",
         minutes: a.minutes
       ),
       dgettext(
         "emails",
         "If that was you, wait and try again, or sign in with an email link. If it was not you, reset your password so only you can sign in."
       )
     ])}
  end

  defp build(:new_device, a) do
    {dgettext("emails", "New sign-in to your account"),
     body(
       [
         hi(a),
         dgettext(
           "emails",
           "We noticed a sign-in to your account from a device we had not seen before."
         )
       ] ++
         device_details(a) ++
         [
           dgettext(
             "emails",
             "If this was you, no action is needed. If it was not, reset your password now."
           )
         ]
     )}
  end

  defp build(:reauth, a) do
    {dgettext("emails", "Confirm it is you"),
     body([
       hi(a),
       dgettext("emails", "Use this link to confirm it is you. It works once, for 15 minutes:"),
       a.url,
       dgettext("emails", "If you did not ask for it, you can ignore this email.")
     ])}
  end

  defp build(:notification, a) do
    {a.title, body(Enum.reject([hi(a), a.body || a.title, a.url], &is_nil/1))}
  end

  defp build(:password_changed, a) do
    {dgettext("emails", "Your password was changed"),
     body([
       hi(a),
       dgettext("emails", "The password on your account was just changed."),
       dgettext(
         "emails",
         "If you did not change it, reset your password now to keep your account safe."
       )
     ])}
  end

  defp device_details(a) do
    device =
      if a[:device], do: [dgettext("emails", "Device: %{device}", device: a.device)], else: []

    ip = if a[:ip], do: [dgettext("emails", "IP address: %{ip}", ip: a.ip)], else: []
    device ++ ip
  end

  defp hi(a), do: dgettext("emails", "Hi %{name},", name: a.name)

  defp body(paragraphs), do: Enum.join(paragraphs, "\n\n") <> "\n"
end
