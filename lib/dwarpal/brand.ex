defmodule Dwarpal.Brand do
  @moduledoc """
  The brand colours and logo, set once and used by the screens, the emails and
  the error pages:

      config :dwarpal,
        brand: [
          primary: "#17634f",
          secondary: "#ffffff",
          accent: "#d9822b",
          tertiary: "#10312a",
          logo: "/images/logo.png"
        ]

  Every one is optional, and the values above are those of `theme.css`, which
  decides where nothing is set. Give `dark: [...]` with any of the four names to
  choose them for the dark theme:

      config :dwarpal,
        brand: [primary: "#17634f", dark: [primary: "#6fc4ad", secondary: "#111716"]]

  | Colour | Used for |
  | --- | --- |
  | `primary` | Buttons, links, the focus ring, emails and error pages |
  | `secondary` | The sidebar's background |
  | `accent` | Highlights: the admin area's header line and icon |
  | `tertiary` | The panel beside the sign-in form |

  The logo appears in emails; use a PNG, since many mail programs do not show
  WebP.
  """

  @default_primary "#17634f"
  @names [:primary, :secondary, :accent, :tertiary]

  @doc "The colours that were set, and those of the dark theme under `:dark`."
  @spec colors() :: %{
          primary: String.t() | nil,
          secondary: String.t() | nil,
          accent: String.t() | nil,
          tertiary: String.t() | nil,
          dark: %{atom() => String.t() | nil}
        }
  def colors do
    @names
    |> Map.new(&{&1, Dwarpal.Config.get([:brand, &1])})
    |> Map.put(:dark, Map.new(@names, &{&1, Dwarpal.Config.get([:brand, :dark, &1])}))
  end

  @doc "The primary colour to draw with: yours, or Dwarpal's."
  @spec primary_or_default() :: String.t()
  def primary_or_default, do: Dwarpal.Config.get([:brand, :primary]) || @default_primary

  @doc "The logo as a full address, or `nil`."
  @spec logo_url() :: String.t() | nil
  def logo_url do
    case Dwarpal.Config.get([:brand, :logo]) do
      "/" <> _ = path -> from_endpoint(path)
      other -> other
    end
  end

  @doc """
  Black or white, whichever reads better on `color`.

      iex> Dwarpal.Brand.text_on("#17634f")
      "#ffffff"

      iex> Dwarpal.Brand.text_on("#ffd400")
      "#000000"
  """
  @spec text_on(String.t()) :: String.t()
  def text_on("#" <> hex) do
    [r, g, b] = channels(hex)
    luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
    # Where black and white give the same contrast.
    if luminance > 0.179, do: "#000000", else: "#ffffff"
  end

  defp channels(<<r::binary-size(1), g::binary-size(1), b::binary-size(1)>>),
    do: channels(r <> r <> g <> g <> b <> b)

  defp channels(<<r::binary-size(2), g::binary-size(2), b::binary-size(2)>>) do
    for hex <- [r, g, b] do
      value = String.to_integer(hex, 16) / 255
      if value <= 0.04045, do: value / 12.92, else: :math.pow((value + 0.055) / 1.055, 2.4)
    end
  end

  # A logo is part of a message read elsewhere, so it needs the whole address.
  defp from_endpoint(path) do
    endpoint = Dwarpal.Config.get(:endpoint)

    if endpoint && Code.ensure_loaded?(endpoint) && function_exported?(endpoint, :url, 0),
      do: String.trim_trailing(endpoint.url(), "/") <> path
  end
end
