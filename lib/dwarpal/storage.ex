defmodule Dwarpal.Storage do
  @moduledoc """
  Where file bytes are kept. An adapter stores, reads and deletes objects by
  key. It knows nothing about workspaces: `Dwarpal.Files` builds the keys, puts
  the workspace in them, and checks every limit before calling an adapter.

  Built in: `Dwarpal.Storage.Local` and `Dwarpal.Storage.S3`. Pick one with
  `config :dwarpal, storage: [adapter: ...]`.
  """

  @type key :: String.t()

  @doc "Stores `data` under `key`, replacing anything there."
  @callback put(key(), data :: binary(), content_type :: String.t()) :: :ok | {:error, term()}

  @doc "Reads the object."
  @callback read(key()) :: {:ok, binary()} | {:error, :not_found | term()}

  @doc "Deletes the object. Deleting one that is not there is not an error."
  @callback delete(key()) :: :ok | {:error, term()}

  @doc """
  A temporary link that downloads the object without going through the app, or
  `{:error, :unsupported}` when the adapter cannot make one.

  Options: `:expires_in` (seconds) and `:filename`, the name a browser saves it
  under.
  """
  @callback signed_url(key(), opts :: keyword()) :: {:ok, String.t()} | {:error, :unsupported}

  @doc """
  A temporary link that accepts one `PUT` of the object, so a browser can send a
  file without it passing through the app. Takes `:expires_in` (seconds).

  The link does not limit what is sent. Keep such uploads apart, and check
  `size/2` and the bytes before trusting one.
  """
  @callback signed_upload_url(key(), opts :: keyword()) ::
              {:ok, String.t()} | {:error, :unsupported}

  @doc "The size of the object in bytes, without reading it."
  @callback size(key(), opts :: keyword()) ::
              {:ok, non_neg_integer()} | {:error, :not_found | term()}

  @doc """
  Saves the object to the file at `path` without holding it in memory. With
  `:max_bytes`, a larger object is refused as `{:error, :too_large}`.
  """
  @callback download(key(), path :: Path.t(), opts :: keyword()) ::
              :ok | {:error, :not_found | :too_large | term()}

  # Added after the adapter behaviour was published, so an adapter may omit them.
  @optional_callbacks signed_upload_url: 2, size: 2, download: 3

  @doc "The adapter module from config."
  @spec adapter() :: module()
  def adapter, do: Dwarpal.Config.get([:storage, :adapter])
end
