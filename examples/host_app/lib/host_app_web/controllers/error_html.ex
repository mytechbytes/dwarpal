defmodule HostAppWeb.ErrorHTML do
  @moduledoc """
  This module is invoked by your endpoint in case of errors on HTML requests.

  See config/config.exs.
  """
  use HostAppWeb, :html

  # If you want to customize your error pages,
  # uncomment the embed_templates/1 call below
  # and add pages to the error directory:
  #
  #   * lib/host_app_web/controllers/error_html/404.html.heex
  #   * lib/host_app_web/controllers/error_html/500.html.heex
  #
  # embed_templates "error_html/*"

  # The default is to render a plain text page based on
  # the template name. For example, "404.html" becomes
  # "Not Found".
  # An app that the workspace has switched off (AP-02): say which one.
  def render("403.html", %{reason: %Dwarpal.Apps.NotEnabledError{name: name}}) do
    name = name |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

    gettext(
      "%{name} is not enabled for this workspace. Ask an owner or admin to switch it on.",
      name: name
    )
  end

  def render(template, _assigns) do
    Phoenix.Controller.status_message_from_template(template)
  end
end
