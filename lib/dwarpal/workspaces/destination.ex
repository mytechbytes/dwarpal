defmodule Dwarpal.Workspaces.Destination do
  @moduledoc false
  # Going to what `Dwarpal.Workspaces.link/2` gives: a path on this host, or a
  # full address on another. It is outside `Dwarpal.Web` so that screens copied
  # by `mix dwarpal.gen.ui` can use it.

  # The option `redirect/2` takes for the link.
  def to("/" <> _ = path), do: [to: path]
  def to(url), do: [external: url]

  # As `push_navigate/2`, loading the page afresh when it is on another host.
  def navigate(socket, link) do
    case to(link) do
      [to: path] -> Phoenix.LiveView.push_navigate(socket, to: path)
      external -> Phoenix.LiveView.redirect(socket, external)
    end
  end
end
