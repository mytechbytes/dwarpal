defmodule Dwarpal.Storage.S3 do
  @moduledoc """
  Keeps objects in an S3-compatible bucket: AWS S3, OCI Object Storage (through
  its S3 compatibility API), MinIO, Cloudflare R2.

      config :dwarpal, storage: [
        adapter: Dwarpal.Storage.S3,
        s3: [
          bucket: "my-bucket",
          region: "ap-hyderabad-1",
          endpoint: "https://NAMESPACE.compat.objectstorage.ap-hyderabad-1.oraclecloud.com",
          access_key_id: System.fetch_env!("S3_KEY_ID"),
          secret_access_key: System.fetch_env!("S3_SECRET")
        ]
      ]

  Put the keys in `config/runtime.exs`. The bucket must be private: files are
  served through the app, or through short-lived signed links.
  """
  @behaviour Dwarpal.Storage

  alias Dwarpal.Storage.S3.Signer

  @impl true
  def put(key, data, content_type) do
    request(:put, key, [{"content-type", content_type}], data)
    |> case do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      other -> failure(other)
    end
  end

  @impl true
  def read(key) do
    case request(:get, key, [], "") do
      {:ok, %{status: 200, body: body}} when is_binary(body) -> {:ok, body}
      {:ok, %{status: 404}} -> {:error, :not_found}
      other -> failure(other)
    end
  end

  @impl true
  def delete(key) do
    case request(:delete, key, [], "") do
      {:ok, %{status: status}} when status in [200, 202, 204, 404] -> :ok
      other -> failure(other)
    end
  end

  @impl true
  def signed_url(key, opts \\ []) do
    config = config()
    expires_in = Keyword.get(opts, :expires_in, config[:url_expires_in])

    {:ok,
     Signer.presign("GET", object_url(key, config), creds(config), config[:region], expires_in)}
  end

  defp request(method, key, headers, body) do
    config = config()
    url = object_url(key, config)
    verb = method |> Atom.to_string() |> String.upcase()
    signed = Signer.sign_headers(verb, url, headers, body, creds(config), config[:region])

    # `decode_body: false` keeps the bytes exactly as stored.
    Req.request(
      [method: method, url: url, headers: signed, body: body, decode_body: false, retry: false] ++
        config[:req_options]
    )
  end

  defp failure({:ok, %{status: status}}), do: {:error, {:http_status, status}}
  defp failure({:error, reason}), do: {:error, reason}

  defp config, do: Dwarpal.Config.get([:storage, :s3])

  defp creds(config),
    do: %{access_key_id: config[:access_key_id], secret_access_key: config[:secret_access_key]}

  defp object_url(key, config) do
    base = config[:endpoint] || "https://s3.#{config[:region]}.amazonaws.com"
    uri = URI.parse(base)

    encoded_key =
      key
      |> String.split("/")
      |> Enum.map_join("/", &URI.encode(&1, fn c -> URI.char_unreserved?(c) end))

    if config[:path_style] do
      %{uri | path: "/#{config[:bucket]}/#{encoded_key}"} |> URI.to_string()
    else
      %{uri | host: "#{config[:bucket]}.#{uri.host}", path: "/#{encoded_key}"} |> URI.to_string()
    end
  end
end
