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

  Every function also takes `:bucket`, to use another bucket than the configured
  one, as when restoring a backup. A browser can only use `signed_upload_url/2`
  if the bucket's CORS rules allow `PUT` from your site.
  """
  @behaviour Dwarpal.Storage

  alias Dwarpal.Storage.S3.Signer

  @impl true
  def put(key, data, content_type, opts \\ []) do
    request(:put, key, [{"content-type", content_type}], data, opts)
    |> case do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      other -> failure(other)
    end
  end

  @impl true
  def read(key, opts \\ []) do
    case request(:get, key, [], "", opts) do
      {:ok, %{status: 200, body: body}} when is_binary(body) -> {:ok, body}
      {:ok, %{status: 404}} -> {:error, :not_found}
      other -> failure(other)
    end
  end

  @impl true
  def delete(key, opts \\ []) do
    case request(:delete, key, [], "", opts) do
      {:ok, %{status: status}} when status in [200, 202, 204, 404] -> :ok
      other -> failure(other)
    end
  end

  @impl true
  def size(key, opts \\ []) do
    case request(:head, key, [], "", opts) do
      {:ok, %{status: 200} = response} -> content_length(response)
      {:ok, %{status: 404}} -> {:error, :not_found}
      other -> failure(other)
    end
  end

  @impl true
  def download(key, path, opts \\ []) do
    max = opts[:max_bytes]

    with {:ok, size} <- size(key, opts),
         :ok <- within(size, max) do
      # Written beside the target, so a failed download leaves nothing there.
      part = path <> ".part"

      result =
        case request(:get, key, [], "", opts, into: File.stream!(part)) do
          {:ok, %{status: 200}} -> keep(part, path, max)
          {:ok, %{status: 404}} -> {:error, :not_found}
          other -> failure(other)
        end

      _ = File.rm(part)
      result
    end
  end

  @impl true
  def signed_url(key, opts \\ []) do
    query =
      case opts[:filename] do
        nil -> []
        name -> [{"response-content-disposition", disposition(name)}]
      end

    {:ok, presign("GET", key, query, opts)}
  end

  @impl true
  def signed_upload_url(key, opts \\ []), do: {:ok, presign("PUT", key, [], opts)}

  defp presign(method, key, query, opts) do
    config = config(opts)
    expires_in = Keyword.get(opts, :expires_in, config[:url_expires_in])
    url = object_url(key, config)

    url =
      if query == [], do: url, else: url <> "?" <> URI.encode_query(query, :rfc3986)

    Signer.presign(method, url, creds(config), config[:region], expires_in)
  end

  defp request(method, key, headers, body, opts, req \\ []) do
    config = config(opts)
    url = object_url(key, config)
    verb = method |> Atom.to_string() |> String.upcase()
    signed = Signer.sign_headers(verb, url, headers, body, creds(config), config[:region])

    # `decode_body: false` keeps the bytes exactly as stored.
    Req.request(
      [method: method, url: url, headers: signed, body: body, decode_body: false, retry: false] ++
        req ++ config[:req_options]
    )
  end

  defp content_length(response) do
    with [value] <- Req.Response.get_header(response, "content-length"),
         {size, ""} <- Integer.parse(value) do
      {:ok, size}
    else
      _ -> {:error, :unknown_size}
    end
  end

  defp within(_size, nil), do: :ok
  defp within(size, max) when size <= max, do: :ok
  defp within(_size, _max), do: {:error, :too_large}

  # The object may have been replaced since its size was read.
  defp keep(part, path, max) do
    with {:ok, %{size: size}} <- File.stat(part),
         :ok <- within(size, max) do
      File.rename(part, path)
    end
  end

  # A plain ASCII name for old browsers, and the exact one for the rest.
  defp disposition(name) do
    plain = String.replace(name, ~r/[^\x20-\x7E]|["\\]/u, "_")
    exact = URI.encode(name, &URI.char_unreserved?/1)
    ~s(attachment; filename="#{plain}"; filename*=UTF-8''#{exact})
  end

  defp failure({:ok, %{status: status}}), do: {:error, {:http_status, status}}
  defp failure({:error, reason}), do: {:error, reason}

  defp config(opts) do
    config = Dwarpal.Config.get([:storage, :s3])
    if bucket = opts[:bucket], do: Keyword.put(config, :bucket, bucket), else: config
  end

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
