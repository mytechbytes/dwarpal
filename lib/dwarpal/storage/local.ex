defmodule Dwarpal.Storage.Local do
  @moduledoc """
  Keeps objects as files under a root folder (`storage.local.root`).

  Good for development and for a single server. It cannot make signed links,
  so downloads go through the app. Keep the folder outside any public path.
  """
  @behaviour Dwarpal.Storage

  @impl true
  def put(key, data, _content_type) do
    with {:ok, path} <- path(key),
         :ok <- File.mkdir_p(Path.dirname(path)) do
      File.write(path, data)
    end
  end

  @impl true
  def read(key) do
    with {:ok, path} <- path(key) do
      case File.read(path) do
        {:error, :enoent} -> {:error, :not_found}
        other -> other
      end
    end
  end

  @impl true
  def delete(key) do
    with {:ok, path} <- path(key) do
      case File.rm(path) do
        {:error, :enoent} -> :ok
        other -> other
      end
    end
  end

  @impl true
  def signed_url(_key, _opts), do: {:error, :unsupported}

  # A key never leaves the root: no absolute paths, no "..", no empty parts.
  defp path(key) when is_binary(key) do
    parts = String.split(key, "/")

    if parts != [] and Enum.all?(parts, &safe_part?/1) do
      {:ok, Path.join([root() | parts])}
    else
      {:error, :invalid_key}
    end
  end

  defp safe_part?(part),
    do: part not in ["", ".", ".."] and not String.contains?(part, ["\\", <<0>>])

  defp root, do: Dwarpal.Config.get([:storage, :local, :root]) |> Path.expand()
end
