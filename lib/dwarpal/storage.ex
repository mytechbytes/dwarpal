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
  """
  @callback signed_url(key(), opts :: keyword()) :: {:ok, String.t()} | {:error, :unsupported}

  @doc "The adapter module from config."
  @spec adapter() :: module()
  def adapter, do: Dwarpal.Config.get([:storage, :adapter])
end
