defmodule Dwarpal.Web.Brand do
  @moduledoc false
  # Puts the brand colours over the theme's. Only what is set is written, so
  # `theme.css` decides the rest.

  use Phoenix.Component

  def style(assigns) do
    assigns = assign(assigns, :css, css(Dwarpal.Brand.colors()))

    ~H"""
    {Phoenix.HTML.raw(@css)}
    """
  end

  @doc false
  # The colours were checked to be hex ones when the config was read. A later
  # declaration wins, so `tertiary` replaces the panel drawn from `primary`,
  # and a colour chosen for the dark theme replaces the one worked out for it.
  def css(colors) do
    dark = Map.get(colors, :dark) || %{}

    light =
      primary(colors[:primary]) ++ accent(colors[:accent]) ++ tertiary(colors[:tertiary])

    dimmed =
      dark_primary(colors[:primary]) ++
        dark_accent(colors[:accent]) ++
        dark_tertiary(colors[:tertiary]) ++
        chosen_dark(dark)

    # The sidebar colour is for the theme it was chosen for: a light one would
    # glare on a dark page.
    sidebar = secondary(colors[:secondary])
    dark_sidebar = secondary(dark[:secondary])

    [
      rule(":root,[data-theme=\"light\"]", light),
      rule("[data-theme=\"dark\"]", dimmed),
      media("dark", dimmed),
      rule("[data-theme=\"light\"]", sidebar),
      media("light", sidebar),
      rule("[data-theme=\"dark\"]", dark_sidebar),
      media("dark", dark_sidebar)
    ]
    |> Enum.join()
    |> case do
      "" -> ""
      rules -> "<style id=\"dwarpal_brand\">" <> rules <> "</style>"
    end
  end

  defp rule(_selector, []), do: ""

  defp rule(selector, declarations) do
    body = Enum.map_join(declarations, ";", fn {name, value} -> "--c-#{name}:#{value}" end)
    "#{selector}{#{body}}"
  end

  # For a page with no stored theme, which follows the system.
  defp media(_scheme, []), do: ""

  defp media(scheme, declarations),
    do:
      "@media (prefers-color-scheme: #{scheme}){#{rule(":root:not([data-theme])", declarations)}}"

  defp primary(nil), do: []

  # Every token of the theme that carries its green.
  defp primary(color) do
    soft = mix(color, 12, "white")
    deep = mix(color, 82, "black")

    [
      {"primary", color},
      {"primary-hover", deep},
      {"primary-soft", soft},
      {"on-primary", Dwarpal.Brand.text_on(color)},
      {"focus", color},
      {"sidebar-active", soft},
      {"on-sidebar-strong", deep},
      {"brand", mix(color, 45, "black")},
      {"on-brand", mix(color, 25, "white")}
    ]
  end

  # On a dark page the light theme's colour is lightened, and dark text goes on it.
  defp dark_primary(nil), do: []

  defp dark_primary(color) do
    lighter = mix(color, 50, "white")
    dim = mix(color, 30, "black")

    [
      {"primary", lighter},
      {"primary-hover", mix(color, 35, "white")},
      {"primary-soft", dim},
      {"on-primary", "#0b1311"},
      {"focus", lighter},
      {"sidebar-active", dim},
      {"on-sidebar-strong", mix(color, 20, "white")},
      {"brand", mix(color, 25, "black")},
      {"on-brand", mix(color, 30, "white")}
    ]
  end

  # A colour chosen for the dark theme is used as it is given.
  defp chosen_primary(nil), do: []

  defp chosen_primary(color) do
    soft = mix(color, 22, "#141b19")

    [
      {"primary", color},
      {"primary-hover", mix(color, 80, "white")},
      {"primary-soft", soft},
      {"on-primary", Dwarpal.Brand.text_on(color)},
      {"focus", color},
      {"sidebar-active", soft},
      {"on-sidebar-strong", mix(color, 40, "white")}
    ]
  end

  defp chosen_dark(dark) do
    accent = if dark[:accent], do: [{"accent", dark[:accent]}], else: []
    chosen_primary(dark[:primary]) ++ accent ++ tertiary(dark[:tertiary])
  end

  defp accent(nil), do: []
  defp accent(color), do: [{"accent", color}]

  defp dark_accent(nil), do: []
  defp dark_accent(color), do: [{"accent", mix(color, 65, "white")}]

  # The panel beside the sign-in form, and the text on it.
  defp tertiary(nil), do: []
  defp tertiary(color), do: [{"brand", color} | panel_text(color)]

  defp dark_tertiary(nil), do: []
  defp dark_tertiary(color), do: [{"brand", mix(color, 75, "black")} | panel_text(color)]

  defp panel_text(color) do
    on = Dwarpal.Brand.text_on(color)
    [{"on-brand", mix(on, 80, color)}, {"on-brand-strong", on}]
  end

  defp secondary(nil), do: []

  # Text on the sidebar is black or white, whichever reads on it.
  defp secondary(color) do
    on = Dwarpal.Brand.text_on(color)

    [
      {"sidebar", color},
      {"on-sidebar", mix(on, 80, color)},
      {"on-sidebar-strong", on},
      {"sidebar-hover", mix(on, 7, color)},
      {"sidebar-active", mix(on, 14, color)}
    ]
  end

  defp mix(color, percent, other), do: "color-mix(in srgb, #{color} #{percent}%, #{other})"
end
