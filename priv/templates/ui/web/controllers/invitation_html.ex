defmodule @@WEB_MODULE@@.InvitationHTML do
  use @@WEB_MODULE@@, :html

  embed_templates("invitation_html/*")

  defp closed_text(:expired),
    do: gettext("It has expired. Ask the person who invited you to send a new one.")

  defp closed_text(:revoked), do: gettext("It was cancelled by the workspace.")
  defp closed_text(:accepted), do: gettext("It has already been used.")
end
