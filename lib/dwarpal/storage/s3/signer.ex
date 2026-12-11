defmodule Dwarpal.Storage.S3.Signer do
  @moduledoc """
  AWS Signature Version 4 for S3, which AWS, OCI Object Storage, MinIO and R2
  all accept. Two forms: an `Authorization` header for requests Dwarpal makes,
  and a query-string signature for links handed to a browser.
  """

  @algorithm "AWS4-HMAC-SHA256"
  @unreserved ~c"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~"

  @type credentials :: %{access_key_id: String.t(), secret_access_key: String.t()}

  @doc "SHA-256 of `data` as lowercase hex."
  def sha256(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

  @doc """
  Signs a request. Returns the headers to send, including `host`,
  `x-amz-date`, `x-amz-content-sha256` and `authorization`.

  `headers` are extra headers to sign. `datetime` is only changed in tests.
  """
  @spec sign_headers(
          String.t(),
          String.t(),
          [{String.t(), String.t()}],
          binary(),
          credentials(),
          String.t(),
          DateTime.t()
        ) :: [{String.t(), String.t()}]
  def sign_headers(method, url, headers, body, creds, region, datetime \\ DateTime.utc_now()) do
    uri = URI.parse(url)
    stamp = amz_datetime(datetime)
    date = String.slice(stamp, 0, 8)
    payload_hash = sha256(body)

    signed =
      headers
      |> Enum.map(fn {k, v} -> {String.downcase(k), String.trim(v)} end)
      |> Kernel.++([
        {"host", host(uri)},
        {"x-amz-content-sha256", payload_hash},
        {"x-amz-date", stamp}
      ])
      |> Enum.sort()

    signed_names = Enum.map_join(signed, ";", &elem(&1, 0))

    canonical =
      Enum.join(
        [
          method,
          canonical_path(uri.path),
          canonical_query(uri.query),
          Enum.map_join(signed, "", fn {k, v} -> "#{k}:#{v}\n" end),
          signed_names,
          payload_hash
        ],
        "\n"
      )

    scope = scope(date, region)
    signature = signature(canonical, stamp, scope, creds, date, region)

    authorization =
      "#{@algorithm} Credential=#{creds.access_key_id}/#{scope}, " <>
        "SignedHeaders=#{signed_names}, Signature=#{signature}"

    signed ++ [{"authorization", authorization}]
  end

  @doc """
  A link that works without credentials until `expires_in` seconds pass.
  """
  @spec presign(String.t(), String.t(), credentials(), String.t(), pos_integer(), DateTime.t()) ::
          String.t()
  def presign(method, url, creds, region, expires_in, datetime \\ DateTime.utc_now()) do
    uri = URI.parse(url)
    stamp = amz_datetime(datetime)
    date = String.slice(stamp, 0, 8)
    scope = scope(date, region)

    params = [
      {"X-Amz-Algorithm", @algorithm},
      {"X-Amz-Credential", "#{creds.access_key_id}/#{scope}"},
      {"X-Amz-Date", stamp},
      {"X-Amz-Expires", Integer.to_string(expires_in)},
      {"X-Amz-SignedHeaders", "host"}
    ]

    query = canonical_query(merge_query(uri.query, params))

    canonical =
      Enum.join(
        [
          method,
          canonical_path(uri.path),
          query,
          "host:#{host(uri)}\n",
          "host",
          "UNSIGNED-PAYLOAD"
        ],
        "\n"
      )

    signature = signature(canonical, stamp, scope, creds, date, region)
    URI.to_string(%{uri | query: query <> "&X-Amz-Signature=" <> signature})
  end

  defp signature(canonical, stamp, scope, creds, date, region) do
    to_sign = Enum.join([@algorithm, stamp, scope, sha256(canonical)], "\n")

    ("AWS4" <> creds.secret_access_key)
    |> hmac(date)
    |> hmac(region)
    |> hmac("s3")
    |> hmac("aws4_request")
    |> hmac(to_sign)
    |> Base.encode16(case: :lower)
  end

  defp hmac(key, data), do: :crypto.mac(:hmac, :sha256, key, data)

  defp scope(date, region), do: "#{date}/#{region}/s3/aws4_request"

  defp amz_datetime(datetime), do: Calendar.strftime(datetime, "%Y%m%dT%H%M%SZ")

  # A default port is left out of the signed host, as HTTP clients send it.
  defp host(%URI{host: host, port: port, scheme: scheme}) do
    default = if scheme == "https", do: 443, else: 80
    if port in [nil, default], do: host, else: "#{host}:#{port}"
  end

  # S3 does not encode the path twice: each segment is encoded once.
  defp canonical_path(nil), do: "/"
  defp canonical_path(""), do: "/"

  defp canonical_path(path) do
    path |> String.split("/") |> Enum.map_join("/", &(&1 |> URI.decode() |> encode()))
  end

  defp canonical_query(nil), do: ""

  defp canonical_query(query) when is_binary(query) do
    query |> URI.query_decoder() |> Enum.to_list() |> canonical_query()
  end

  defp canonical_query(pairs) when is_list(pairs) do
    pairs
    |> Enum.map(fn {k, v} -> {encode(k), encode(v)} end)
    |> Enum.sort()
    |> Enum.map_join("&", fn {k, v} -> "#{k}=#{v}" end)
  end

  defp merge_query(nil, params), do: params
  defp merge_query(query, params), do: Enum.to_list(URI.query_decoder(query)) ++ params

  # RFC 3986 percent-encoding: only unreserved characters stay as they are.
  defp encode(value) do
    for <<byte <- value>>, into: "" do
      if byte in @unreserved,
        do: <<byte>>,
        else: "%" <> Base.encode16(<<byte>>, case: :upper)
    end
  end
end
