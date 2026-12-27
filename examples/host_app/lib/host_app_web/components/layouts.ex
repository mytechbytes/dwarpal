defmodule HostAppWeb.Layouts do
  @moduledoc """
  The layouts of this app: the HTML document, and the page frame that comes
  with Dwarpal. Replace `app/1` with your own, and name this module in
  `config :dwarpal, web: [layouts:]`, to change the frame of every screen.
  """
  use HostAppWeb, :html

  embed_templates("layouts/*")

  defdelegate app(assigns), to: Dwarpal.Web.Layouts
  defdelegate flash_group(assigns), to: Dwarpal.Web.Layouts
  defdelegate theme_toggle(assigns), to: Dwarpal.Web.Layouts
end
