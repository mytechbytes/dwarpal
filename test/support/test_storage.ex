defmodule Dwarpal.TestStorage do
  @moduledoc """
  An in-memory storage adapter for tests, with failures that can be switched on.
  The table is created once in `test_helper.exs`.
  """
  @behaviour Dwarpal.Storage

  @table :dwarpal_test_storage

  def init, do: :ets.new(@table, [:named_table, :public, :set])

  @doc "Empties the store and clears failures."
  def reset, do: :ets.delete_all_objects(@table)

  @doc "Makes `:put`, `:read` or `:delete` return `{:error, reason}` until `reset/0`."
  def fail(operation, reason \\ :boom), do: :ets.insert(@table, {{:fail, operation}, reason})

  def keys, do: for({{:object, key}, _} <- :ets.tab2list(@table), do: key)
  def stored?(key), do: :ets.member(@table, {:object, key})
  def tamper(key, data), do: :ets.insert(@table, {{:object, key}, {data, "tampered"}})

  @impl true
  def put(key, data, content_type) do
    with :ok <- check(:put),
         do: :ets.insert(@table, {{:object, key}, {data, content_type}}) && :ok
  end

  @impl true
  def read(key) do
    with :ok <- check(:read) do
      case :ets.lookup(@table, {:object, key}) do
        [{_, {data, _type}}] -> {:ok, data}
        [] -> {:error, :not_found}
      end
    end
  end

  @impl true
  def delete(key) do
    with :ok <- check(:delete), do: :ets.delete(@table, {:object, key}) && :ok
  end

  @impl true
  def signed_url(key, _opts), do: {:ok, "https://files.test/" <> key <> "?signature=test"}

  defp check(operation) do
    case :ets.lookup(@table, {:fail, operation}) do
      [{_, reason}] -> {:error, reason}
      [] -> :ok
    end
  end
end
