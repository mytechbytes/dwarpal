defmodule HostAppWeb.InvitationHTML do
  use HostAppWeb, :html

  embed_templates "invitation_html/*"

  defp closed_text(:expired),
    do: "It has expired. Ask the person who invited you to send a new one."

  defp closed_text(:revoked), do: "It was cancelled by the workspace."
  defp closed_text(:accepted), do: "It has already been used."
end
