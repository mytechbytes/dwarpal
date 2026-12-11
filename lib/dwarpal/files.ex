defmodule Dwarpal.Files do
  @moduledoc """
  Files that belong to a workspace: store, read, list and delete (storage layer
  only; there is no browser UI).

      {:ok, file} = Dwarpal.Files.put(scope, upload)      # a Plug.Upload
      {:ok, file} = Dwarpal.Files.put_binary(scope, data, filename: "a.png", content_type: "image/png")
      {:ok, data} = Dwarpal.Files.read(scope, file.id)
      {:ok, url}  = Dwarpal.Files.url(scope, file.id)     # when the adapter can
      {:ok, _}    = Dwarpal.Files.delete(scope, file.id)

  ## Isolation

    * Every call needs a scope with a workspace and raises
      `Dwarpal.MissingScopeError` without one.
    * The file records are under row-level security, and every lookup also
      filters by workspace, so a workspace cannot find another's files by id.
    * Storage keys start with `workspaces/<workspace id>/` and use a random id,
      never the file name. A record whose key does not start with its own
      workspace's prefix is refused on read.

  ## Limits (config `storage`)

  `max_size_bytes`, `allowed_types` (checked against the file's bytes, see
  `Dwarpal.Files.ContentType`) and `quota_bytes` per workspace.

  Errors from `put/3`: `:empty`, `:too_large`, `:type_not_allowed`,
  `:type_mismatch`, `:quota_exceeded`, `:unreadable`, `{:storage, reason}`.
  """

  import Ecto.Query, warn: false

  require Logger

  alias Dwarpal.Files.{Cleanup, ContentType}
  alias Dwarpal.Files.File, as: StoredFile
  alias Dwarpal.{Query, Scope, Storage, Tenant}

  defp repo, do: Dwarpal.Config.get(:repo)
  defp setting(key), do: Dwarpal.Config.get([:storage, key])

  ## Storing

  @doc """
  Stores an uploaded file (a `Plug.Upload`, or any map with `:path`,
  `:filename` and `:content_type`).
  """
  @spec put(
          Scope.t(),
          %{path: Path.t(), filename: String.t(), content_type: String.t()},
          keyword()
        ) ::
          {:ok, StoredFile.t()} | {:error, term()}
  def put(%Scope{} = scope, %{path: path, filename: name, content_type: type}, _opts \\ []) do
    Query.workspace_id!(scope)

    # The size is checked before the file is read into memory.
    with {:ok, %{size: size}} <- File.stat(path),
         :ok <- check_size(size),
         {:ok, data} <- File.read(path) do
      store(scope, data, name, type)
    else
      {:error, :too_large} = error -> error
      {:error, _posix} -> {:error, :unreadable}
    end
  end

  @doc "Stores `data`. Needs `:filename` and `:content_type` options."
  @spec put_binary(Scope.t(), binary(), keyword()) :: {:ok, StoredFile.t()} | {:error, term()}
  def put_binary(%Scope{} = scope, data, opts) when is_binary(data) do
    Query.workspace_id!(scope)
    store(scope, data, Keyword.fetch!(opts, :filename), Keyword.fetch!(opts, :content_type))
  end

  defp store(scope, data, name, claimed_type) do
    workspace_id = Query.workspace_id!(scope)
    type = ContentType.normalize(claimed_type)
    size = byte_size(data)

    with :ok <- check_not_empty(size),
         :ok <- check_size(size),
         :ok <- check_allowed(type),
         :ok <- ContentType.check(type, data),
         :ok <- check_quota(scope, size) do
      key = build_key(workspace_id)

      case Storage.adapter().put(key, data, type) do
        :ok -> record(scope, key, data, name, type)
        {:error, reason} -> {:error, {:storage, reason}}
      end
    end
  end

  # The quota is checked again under a lock when the record is saved, so two
  # uploads at once cannot both slip under it.
  defp record(scope, key, data, name, type) do
    workspace_id = Query.workspace_id!(scope)
    repo = repo()

    result =
      Tenant.transaction(scope, fn ->
        repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [workspace_id])

        case check_quota(scope, byte_size(data)) do
          :ok ->
            %StoredFile{
              workspace_id: workspace_id,
              uploaded_by_id: scope.user && scope.user.id,
              name: clean_name(name),
              content_type: type,
              size: byte_size(data),
              checksum: sha256(data),
              storage_key: key
            }
            |> repo.insert!()

          {:error, reason} ->
            repo.rollback(reason)
        end
      end)

    case result do
      {:ok, file} ->
        {:ok, file}

      {:error, reason} ->
        remove_object(workspace_id, key)
        {:error, reason}
    end
  rescue
    error ->
      remove_object(Query.workspace_id!(scope), key)
      reraise error, __STACKTRACE__
  end

  defp check_not_empty(0), do: {:error, :empty}
  defp check_not_empty(_), do: :ok

  defp check_size(size),
    do: if(size > setting(:max_size_bytes), do: {:error, :too_large}, else: :ok)

  defp check_allowed(nil), do: {:error, :type_not_allowed}

  defp check_allowed(type),
    do: if(type in setting(:allowed_types), do: :ok, else: {:error, :type_not_allowed})

  defp check_quota(scope, size) do
    case setting(:quota_bytes) do
      :infinity -> :ok
      quota -> if usage(scope) + size > quota, do: {:error, :quota_exceeded}, else: :ok
    end
  end

  defp build_key(workspace_id),
    do: "workspaces/#{workspace_id}/#{Date.utc_today().year}/#{Ecto.UUID.generate()}"

  defp key_prefix(workspace_id), do: "workspaces/#{workspace_id}/"

  defp sha256(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

  # Only the last part of a path, with no control characters.
  defp clean_name(name) when is_binary(name) do
    cleaned =
      name
      |> String.split(["/", "\\"])
      |> List.last()
      |> String.replace(~r/[\x00-\x1F\x7F]/u, "")
      |> String.trim()
      |> String.slice(0, 255)

    if cleaned in ["", ".", ".."], do: "file", else: cleaned
  end

  defp clean_name(_), do: "file"

  ## Finding

  @doc "How many bytes the workspace's files use."
  @spec usage(Scope.t()) :: non_neg_integer()
  def usage(%Scope{} = scope) do
    query = from(f in StoredFile, select: coalesce(sum(f.size), 0))

    {:ok, total} =
      Tenant.transaction(scope, fn -> query |> Query.scoped(scope) |> repo().one() end)

    case total do
      %Decimal{} = decimal -> Decimal.to_integer(decimal)
      number -> number
    end
  end

  @doc "A file of the scope's workspace, or `{:error, :not_found}`."
  @spec get(Scope.t(), Ecto.UUID.t()) :: {:ok, StoredFile.t()} | {:error, :not_found}
  def get(%Scope{} = scope, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        {:ok, file} =
          Tenant.transaction(scope, fn ->
            StoredFile |> Query.scoped(scope) |> where([f], f.id == ^id) |> repo().one()
          end)

        if file, do: {:ok, file}, else: {:error, :not_found}

      :error ->
        Query.workspace_id!(scope)
        {:error, :not_found}
    end
  end

  @doc "The workspace's files, newest first. Options: `:limit` (default 50), `:offset`."
  @spec list(Scope.t(), keyword()) :: [StoredFile.t()]
  def list(%Scope{} = scope, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)

    {:ok, files} =
      Tenant.transaction(scope, fn ->
        StoredFile
        |> Query.scoped(scope)
        |> order_by([f], desc: f.inserted_at, desc: f.id)
        |> limit(^limit)
        |> offset(^offset)
        |> repo().all()
      end)

    files
  end

  ## Reading

  @doc """
  Reads a file's bytes. Takes an id or a file from `get/2`. The bytes are
  checked against the saved checksum.
  """
  @spec read(Scope.t(), Ecto.UUID.t() | StoredFile.t()) ::
          {:ok, binary()} | {:error, :not_found | :corrupt | term()}
  def read(%Scope{} = scope, file_or_id) do
    with {:ok, file} <- fetch(scope, file_or_id),
         {:ok, data} <- Storage.adapter().read(file.storage_key) do
      if sha256(data) == file.checksum, do: {:ok, data}, else: {:error, :corrupt}
    end
  end

  @doc """
  A temporary download link, for adapters that can make one (S3). Returns
  `{:error, :unsupported}` otherwise; serve the bytes from `read/2` instead.
  """
  @spec url(Scope.t(), Ecto.UUID.t() | StoredFile.t(), keyword()) ::
          {:ok, String.t()} | {:error, :not_found | :unsupported}
  def url(%Scope{} = scope, file_or_id, opts \\ []) do
    with {:ok, file} <- fetch(scope, file_or_id) do
      Storage.adapter().signed_url(file.storage_key, opts)
    end
  end

  # Looks the file up again in this scope, even when given a struct, so a file
  # loaded for another workspace cannot be passed in.
  defp fetch(scope, %StoredFile{id: id}), do: fetch(scope, id)

  defp fetch(scope, id) do
    workspace_id = Query.workspace_id!(scope)

    with {:ok, file} <- get(scope, id) do
      if String.starts_with?(file.storage_key, key_prefix(workspace_id)),
        do: {:ok, file},
        else: {:error, :not_found}
    end
  end

  ## Deleting

  @doc """
  Deletes a file: the record first, then the stored object. If the object
  cannot be removed, its key is kept for `purge_cleanups/1` and the delete
  still succeeds.
  """
  @spec delete(Scope.t(), Ecto.UUID.t() | StoredFile.t()) ::
          {:ok, StoredFile.t()} | {:error, :not_found}
  def delete(%Scope{} = scope, file_or_id) do
    with {:ok, file} <- fetch(scope, file_or_id) do
      {:ok, _} = Tenant.transaction(scope, fn -> repo().delete!(file) end)
      remove_object(file.workspace_id, file.storage_key)
      {:ok, file}
    end
  end

  # Deletes the object, or remembers the key to try again later.
  defp remove_object(workspace_id, key) do
    case Storage.adapter().delete(key) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning("Dwarpal could not delete #{key}: #{inspect(reason)}")

        {:ok, _} =
          Tenant.transaction(workspace_id, fn -> save_cleanup(workspace_id, key, reason) end)

        :error
    end
  end

  defp save_cleanup(workspace_id, key, reason) do
    repo().insert!(
      %Cleanup{workspace_id: workspace_id, storage_key: key, last_error: inspect(reason)},
      on_conflict: [set: [last_error: inspect(reason)], inc: [attempts: 1]],
      conflict_target: :storage_key
    )
  end

  @doc """
  Tries again to delete objects that could not be removed. Call it from a
  scheduled job. Returns how many were removed and how many failed again.
  """
  @spec purge_cleanups(keyword()) :: %{deleted: non_neg_integer(), failed: non_neg_integer()}
  def purge_cleanups(opts \\ []) do
    batch = Keyword.get(opts, :limit, 100)

    rows =
      Tenant.system(fn ->
        repo().all(from c in Cleanup, order_by: c.inserted_at, limit: ^batch)
      end)

    Enum.reduce(rows, %{deleted: 0, failed: 0}, fn row, acc ->
      case Storage.adapter().delete(row.storage_key) do
        :ok ->
          Tenant.system(fn -> repo().delete!(row) end)
          %{acc | deleted: acc.deleted + 1}

        {:error, reason} ->
          Tenant.system(fn ->
            row
            |> Ecto.Changeset.change(attempts: row.attempts + 1, last_error: inspect(reason))
            |> repo().update!()
          end)

          %{acc | failed: acc.failed + 1}
      end
    end)
  end
end
