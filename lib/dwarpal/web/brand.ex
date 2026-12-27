defmodule Dwarpal.Web.Brand do
  @moduledoc false
  # Puts the brand colour over the theme's primary colour. Nothing is written
  # when no colour is set, so `theme.css` decides.

  use Phoenix.Component

  def style(assigns) do
    assigns = assign(assigns, :css, css(Dwarpal.Brand.color()))

    ~H"""
    {Phoenix.HTML.raw(@css)}
    """
  end

  @doc false
  # The colour was checked to be a hex one when the config was read.
  def css(nil), do: ""

  def css(color) do
    deep = "color-mix(in srgb, #{color} 82%, black)"
    soft = "color-mix(in srgb, #{color} 12%, white)"

    light =
      vars(color, deep, soft, Dwarpal.Brand.text_on(color), %{
        strong: deep,
        panel: "color-mix(in srgb, #{color} 45%, black)",
        on_panel: "color-mix(in srgb, #{color} 25%, white)"
      })

    # On a dark page the colour is lightened, and dark text goes on it.
    dark =
      vars(
        "color-mix(in srgb, #{color} 50%, white)",
        "color-mix(in srgb, #{color} 35%, white)",
        "color-mix(in srgb, #{color} 30%, black)",
        "#0b1311",
        %{
          strong: "color-mix(in srgb, #{color} 20%, white)",
          panel: "color-mix(in srgb, #{color} 25%, black)",
          on_panel: "color-mix(in srgb, #{color} 30%, white)"
        }
      )

    "<style id=\"dwarpal_brand\">" <>
      ":root,[data-theme=\"light\"]{#{light}}" <>
      "[data-theme=\"dark\"]{#{dark}}" <>
      "@media (prefers-color-scheme: dark){:root:not([data-theme]){#{dark}}}" <>
      "</style>"
  end

  # Every token of the theme that carries its green: actions, the focus ring,
  # the sidebar's highlight and the panel beside the sign-in form.
  defp vars(primary, hover, soft, on, other) do
    "--c-primary:#{primary};--c-primary-hover:#{hover};" <>
      "--c-primary-soft:#{soft};--c-on-primary:#{on};--c-focus:#{primary};" <>
      "--c-sidebar-active:#{soft};--c-on-sidebar-strong:#{other.strong};" <>
      "--c-brand:#{other.panel};--c-on-brand:#{other.on_panel}"
  end
end
