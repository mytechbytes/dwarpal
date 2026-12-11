defmodule Dwarpal.TestTemplates do
  @moduledoc false
  # A host-style templates module that also returns an HTML body.
  @behaviour Dwarpal.Email.Templates

  @impl true
  def render(:magic_link, %{url: url}),
    do: {"Custom subject", "Custom text #{url}", "<p>#{url}</p>"}

  def render(kind, assigns), do: Dwarpal.Email.Default.render(kind, assigns)
end
