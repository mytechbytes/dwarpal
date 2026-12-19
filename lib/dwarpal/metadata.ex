defmodule Dwarpal.Metadata do
  @moduledoc """
  A free-form `metadata` map on users and workspaces, for your app's own fields.

  Dwarpal never reads it. Use it for small, simple extras, such as a phone
  number, a company name, a plan note or a UI preference. For anything you need
  to query, index, validate in depth or relate to other tables, use a table of
  your own that points at the user or workspace (see the
  [extending guide](extending.html)).

  Keys are strings. Values are anything that encodes to JSON: strings, numbers,
  booleans, lists and nested maps. The whole map may be up to #{16_384} bytes
  once encoded.

  Read it on the struct, `user.metadata["phone"]`. Change it with
  `Dwarpal.Accounts.put_user_metadata/2` and
  `Dwarpal.Workspaces.put_workspace_metadata/2`, which merge the keys you pass
  into what is stored; a `nil` value removes that key.
  """

  import Ecto.Changeset, except: [merge: 2]
  import Ecto.Query, only: [from: 2]

  @max_bytes 16_384

  @doc "The most bytes a metadata map may take once encoded as JSON."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc """
  Merges `changes` into the `current` map. A `nil` value removes the key. Keys
  may be atoms or strings and are stored as strings.
  """
  @spec merge(map(), map()) :: map()
  def merge(current, changes) when is_map(current) and is_map(changes) do
    Enum.reduce(changes, current, fn
      {key, nil}, acc -> Map.delete(acc, to_string(key))
      {key, value}, acc -> Map.put(acc, to_string(key), value)
    end)
  end

  @doc """
  Merges `changes` into the stored metadata of `struct`'s row. The row is read
  again under a lock, so two changes at once both survive and a stale struct
  does not wipe out keys saved since it was loaded. Returns the updated struct.
  """
  @spec update(Ecto.Repo.t(), Ecto.Schema.t(), map()) ::
          {:ok, Ecto.Schema.t()} | {:error, Ecto.Changeset.t()}
  def update(repo, %module{id: id}, changes) when is_map(changes) do
    mode = if repo.in_transaction?(), do: [mode: :savepoint], else: []

    repo.transaction(
      fn ->
        row = repo.one!(from s in module, where: s.id == ^id, lock: "FOR UPDATE")

        case repo.update(changeset(row, changes)) do
          {:ok, updated} -> updated
          {:error, changeset} -> repo.rollback(changeset)
        end
      end,
      mode
    )
  end

  @doc """
  A changeset that sets the schema's `metadata` to `current` merged with
  `changes`, and checks that it is JSON-encodable and not too big.
  """
  @spec changeset(Ecto.Schema.t(), map()) :: Ecto.Changeset.t()
  def changeset(struct, changes) when is_map(changes) do
    merged = merge(struct.metadata || %{}, changes)

    struct
    |> change(metadata: merged)
    |> validate_size()
  end

  defp validate_size(changeset) do
    case Jason.encode(get_field(changeset, :metadata)) do
      {:ok, json} when byte_size(json) <= @max_bytes ->
        changeset

      {:ok, _} ->
        add_error(changeset, :metadata, "is too big (at most %{max} bytes)", max: @max_bytes)

      {:error, _} ->
        add_error(changeset, :metadata, "must hold only values that encode to JSON")
    end
  end
end
