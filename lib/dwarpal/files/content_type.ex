defmodule Dwarpal.Files.ContentType do
  @moduledoc """
  Checks a file's claimed content type against its first bytes. The type a
  browser sends, and the file's extension, are only claims; a renamed `.exe`
  can carry either.

  Types with a known signature (PNG, JPEG, GIF, WebP, PDF, ZIP and the Office
  formats that are ZIP files) must match their bytes. Other types, such as
  `text/plain`, are accepted as claimed, unless the bytes are clearly one of
  the types above.
  """

  @aliases %{"image/jpg" => "image/jpeg", "image/pjpeg" => "image/jpeg"}

  @signed ~w(image/png image/jpeg image/gif image/webp application/pdf application/zip)

  @doc "A claimed type in its plain form: lowercase, without parameters."
  @spec normalize(term()) :: String.t() | nil
  def normalize(type) when is_binary(type) do
    plain = type |> String.split(";") |> hd() |> String.trim() |> String.downcase()
    if plain == "", do: nil, else: Map.get(@aliases, plain, plain)
  end

  def normalize(_), do: nil

  @doc "The type the bytes say they are, or `nil` when they match no known signature."
  @spec sniff(binary()) :: String.t() | nil
  def sniff(<<0x89, "PNG\r\n", 0x1A, "\n", _::binary>>), do: "image/png"
  def sniff(<<0xFF, 0xD8, 0xFF, _::binary>>), do: "image/jpeg"
  def sniff(<<"GIF87a", _::binary>>), do: "image/gif"
  def sniff(<<"GIF89a", _::binary>>), do: "image/gif"
  def sniff(<<"RIFF", _::binary-size(4), "WEBP", _::binary>>), do: "image/webp"
  def sniff(<<"%PDF-", _::binary>>), do: "application/pdf"
  def sniff(<<"PK", 3, 4, _::binary>>), do: "application/zip"
  def sniff(<<"PK", 5, 6, _::binary>>), do: "application/zip"
  def sniff(_), do: nil

  @doc "`:ok` when `claimed` is consistent with `data`, else `{:error, :type_mismatch}`."
  @spec check(String.t(), binary()) :: :ok | {:error, :type_mismatch}
  def check(claimed, data) do
    case {sniff(data), signed?(claimed)} do
      {nil, false} -> :ok
      {nil, true} -> {:error, :type_mismatch}
      {sniffed, _} -> if consistent?(claimed, sniffed), do: :ok, else: {:error, :type_mismatch}
    end
  end

  defp signed?(type), do: type in @signed or office?(type)

  defp consistent?(claimed, sniffed) when claimed == sniffed, do: true
  defp consistent?(claimed, "application/zip"), do: office?(claimed)
  defp consistent?(_claimed, _sniffed), do: false

  # .docx, .xlsx and .pptx are ZIP files.
  defp office?(type),
    do: String.starts_with?(type, "application/vnd.openxmlformats-officedocument.")
end
