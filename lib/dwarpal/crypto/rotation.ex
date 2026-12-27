defmodule Dwarpal.Crypto.Rotation do
  @moduledoc """
  Moves every stored secret to the current `encryption_key`.

  `mix dwarpal.encryption.rotate` calls `run/0`; in a release, call it from
  `bin/my_app rpc`. It can be run again: what is already under the current key
  is left alone, and a secret changed while it runs is not overwritten.
  """

  import Ecto.Query

  alias Dwarpal.Accounts.UserTotp
  alias Dwarpal.ApiKeys.ApiKey
  alias Dwarpal.Crypto
  alias Dwarpal.Tenant
  alias Dwarpal.Webhooks.Endpoint
  alias Dwarpal.Workspaces.SsoConnection
  alias Dwarpal.Workspaces.Workspace

  @typedoc """
  `moved` were re-encrypted, `current` already were, and `unreadable` fit no
  configured key.
  """
  @type result :: %{
          moved: non_neg_integer(),
          current: non_neg_integer(),
          unreadable: non_neg_integer()
        }

  @tenant_columns [
    {SsoConnection, :client_secret},
    {Endpoint, :secret},
    {Endpoint, :previous_secret},
    {ApiKey, :secret_encrypted}
  ]

  @doc "Re-encrypts what is under an earlier key."
  @spec run() :: result()
  def run, do: walk(&move/4)

  @doc "Counts what `run/0` would do, changing nothing."
  @spec check() :: result()
  def check, do: walk(fn _schema, _field, _row, _plain -> :ok end)

  defp walk(change) do
    empty = %{moved: 0, current: 0, unreadable: 0}
    result = column(UserTotp, :secret, change, empty)

    if Dwarpal.Tenancy.workspaces?(Dwarpal.Config.get(:tenancy)) do
      # A workspace's secrets are read as that workspace, as row security asks.
      ids = Tenant.system(fn -> repo().all(from w in Workspace, select: w.id) end)

      Enum.reduce(ids, result, fn id, result ->
        {:ok, result} =
          Tenant.transaction(id, fn ->
            Enum.reduce(@tenant_columns, result, fn {schema, field}, result ->
              column(where(schema, [r], r.workspace_id == ^id), field, change, result)
            end)
          end)

        result
      end)
    else
      result
    end
  end

  defp column(queryable, field, change, result) do
    query = Ecto.Queryable.to_query(queryable)
    {_table, schema} = query.from.source

    # An app may not have the table: the feature came after its migrations.
    if table?(schema) do
      query
      |> where([r], not is_nil(field(r, ^field)))
      |> select([r], {r.id, field(r, ^field)})
      |> repo().all()
      |> Enum.reduce(result, fn {_id, blob} = row, result ->
        outcome = outcome(blob, fn plain -> change.(schema, field, row, plain) end)
        Map.update!(result, outcome, &(&1 + 1))
      end)
    else
      result
    end
  end

  defp outcome(blob, change) do
    with false <- Crypto.current?(blob),
         {:ok, plain} <- Crypto.decrypt(blob) do
      change.(plain)
      :moved
    else
      true -> :current
      :error -> :unreadable
    end
  end

  # Only the old value is replaced, so a secret changed meanwhile is kept.
  defp move(schema, field, {id, blob}, plain) do
    schema
    |> where([r], r.id == ^id and field(r, ^field) == ^blob)
    |> repo().update_all(set: [{field, Crypto.encrypt(plain)}])
  end

  defp table?(schema) do
    %{rows: [[found]]} =
      repo().query!("SELECT to_regclass($1) IS NOT NULL", [schema.__schema__(:source)])

    found
  end

  defp repo, do: Dwarpal.Config.get(:repo)
end
