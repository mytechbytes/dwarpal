defmodule Dwarpal.Brand do
  @moduledoc """
  The brand colour and logo, set once and used by the screens, the emails and
  the error pages:

      config :dwarpal, brand: [color: "#17634f", logo: "/images/logo.png"]

  Both are optional. Without a colour the screens keep the colours of your
  `theme.css`, and emails and error pages use Dwarpal's green. The logo appears
  in emails; use a PNG, since many mail programs do not show WebP.
  """

  @default_color "#17634f"

  @doc "The colour that was set, or `nil`."
  @spec color() :: String.t() | nil
  def color, do: Dwarpal.Config.get([:brand, :color])

  @doc "The colour to draw with: yours, or Dwarpal's."
  @spec color_or_default() :: String.t()
  def color_or_default, do: color() || @default_color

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
