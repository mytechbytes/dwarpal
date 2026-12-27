defmodule Dwarpal.Web.Frame do
  @moduledoc false
  # What the screens in the package call `Layouts`: the app's own page frame
  # when it names one, and Dwarpal's when it does not.

  def app(assigns), do: (Dwarpal.Config.get([:web, :layouts]) || Dwarpal.Web.Layouts).app(assigns)

  defdelegate flash_group(assigns), to: Dwarpal.Web.Layouts
  defdelegate theme_toggle(assigns), to: Dwarpal.Web.Layouts
end
