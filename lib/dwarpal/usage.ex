defmodule Dwarpal.Usage do
  @moduledoc """
  Counters that stop at a limit, such as documents a month or lookups a day.

  A counter belongs to a *target*: a workspace, a user, a scope (its workspace,
  else its user) or any string, such as a visitor's address. Each name counts
  over a period, `:day`, `:month` or `:lifetime` (the default):

      config :dwarpal,
        usage: [time_zone: "Asia/Kolkata", periods: [documents: :month]]

      case Dwarpal.Usage.consume(scope, :documents) do
        {:ok, _used} -> create_document(scope)
        {:error, :limit_reached} -> :upgrade
      end

  For a workspace the limit is the plan's quota of the same name
  (`Dwarpal.Plans.quota/2`); pass `:limit` for anything else. No limit means
  unlimited. Other options: `:amount` (default 1), `:period` and `:time_zone`.
  """

  import Ecto.Query

  alias Dwarpal.{Plans, Scope, Tenant}
  alias Dwarpal.Accounts.User
  alias Dwarpal.Workspaces.Workspace

  @type target :: Scope.t() | Workspace.t() | User.t() | String.t()
  @table "dwarpal_usage_counters"

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc """
  Adds to the counter only if it stays within the limit, in one statement, so
  two requests cannot both take the last unit. Returns `{:ok, count}` or
  `{:error, :limit_reached}`.
  """
  @spec consume(target(), atom() | String.t(), keyword()) ::
          {:ok, pos_integer()} | {:error, :limit_reached}
  def consume(target, name, opts \\ []) do
    amount = amount(opts)
    limit = limit_for(target, name, opts)

    if limit && amount > limit do
      {:error, :limit_reached}
    else
      add(target, name, amount, limit, opts)
    end
  end

  @doc "How many are used in the current period."
  @spec used(target(), atom() | String.t(), keyword()) :: non_neg_integer()
  def used(target, name, opts \\ []) do
    {key, _} = key(target)
    {_, stamp} = period(name, opts)

    Tenant.system(fn ->
      repo().one(
        from c in @table,
          where: c.key == ^key and c.name == ^to_string(name) and c.period == ^stamp,
          select: c.count
      )
    end) || 0
  end

  @doc "How many are left, or `:unlimited`. Changes nothing."
  @spec remaining(target(), atom() | String.t(), keyword()) :: non_neg_integer() | :unlimited
  def remaining(target, name, opts \\ []) do
    case limit_for(target, name, opts) do
      nil -> :unlimited
      limit -> max(limit - used(target, name, opts), 0)
    end
  end

  @doc "Gives back one (or `:amount`), for work that did not happen. Never below zero."
  @spec refund(target(), atom() | String.t(), keyword()) :: :ok
  def refund(target, name, opts \\ []) do
    {key, _} = key(target)
    {_, stamp} = period(name, opts)
    amount = amount(opts)

    Tenant.system(fn ->
      from(c in @table,
        where: c.key == ^key and c.name == ^to_string(name) and c.period == ^stamp,
        update: [set: [count: fragment("GREATEST(? - ?, 0)", c.count, ^amount)]]
      )
      |> repo().update_all([])
    end)

    :ok
  end

  @doc false
  # Old daily and monthly counters, for maintenance (AP-17).
  def prune do
    now = DateTime.utc_now()
    day = DateTime.add(now, -40 * 86_400, :second)
    month = DateTime.add(now, -400 * 86_400, :second)

    {count, _} =
      Tenant.system(fn ->
        repo().delete_all(
          from c in @table,
            where:
              (fragment("length(?) = 10", c.period) and c.updated_at < ^day) or
                (fragment("length(?) = 7", c.period) and c.updated_at < ^month)
        )
      end)

    count
  end

  defp add(target, name, amount, limit, opts) do
    {key, workspace_id} = key(target)
    {_, stamp} = period(name, opts)
    now = DateTime.utc_now(:second)

    row = %{
      key: key,
      name: to_string(name),
      period: stamp,
      workspace_id: workspace_id && Ecto.UUID.dump!(workspace_id),
      count: amount,
      updated_at: now
    }

    increment =
      from(c in @table,
        update: [set: [count: fragment("? + ?", c.count, ^amount), updated_at: ^now]]
      )

    increment =
      if limit,
        do: where(increment, [c], fragment("? + ? <= ?", c.count, ^amount, ^limit)),
        else: increment

    result =
      Tenant.system(fn ->
        repo().insert_all(@table, [row],
          on_conflict: increment,
          conflict_target: [:key, :name, :period],
          returning: [:count]
        )
      end)

    case result do
      {1, [%{count: count}]} -> {:ok, count}
      {0, _} -> {:error, :limit_reached}
    end
  end

  defp amount(opts) do
    case Keyword.get(opts, :amount, 1) do
      amount when is_integer(amount) and amount > 0 -> amount
      other -> raise ArgumentError, ":amount must be a positive integer, got: #{inspect(other)}"
    end
  end

  defp limit_for(target, name, opts) do
    case Keyword.fetch(opts, :limit) do
      {:ok, limit} -> limit
      :error -> plan_quota(target, name)
    end
  end

  defp plan_quota(%Scope{workspace: %Workspace{} = workspace}, name),
    do: Plans.quota(workspace, name)

  defp plan_quota(%Workspace{} = workspace, name), do: Plans.quota(workspace, name)
  defp plan_quota(_target, _name), do: nil

  defp key(%Scope{workspace: %Workspace{} = workspace}), do: key(workspace)
  defp key(%Scope{user: %User{} = user}), do: key(user)
  defp key(%Workspace{id: id}), do: {"workspace:" <> id, id}
  defp key(%User{id: id}), do: {"user:" <> id, nil}
  defp key(key) when is_binary(key) and key != "", do: {"key:" <> key, nil}

  # Postgres has the time zone database, so it says which day it is there.
  defp period(name, opts) do
    period = opts[:period] || configured_period(name)
    zone = opts[:time_zone] || Dwarpal.Config.get([:usage, :time_zone])

    format =
      case period do
        :day -> "YYYY-MM-DD"
        :month -> "YYYY-MM"
        :lifetime -> nil
      end

    if format do
      %{rows: [[stamp]]} =
        repo().query!("SELECT to_char(now() AT TIME ZONE $1, $2)", [zone, format])

      {period, stamp}
    else
      {period, "lifetime"}
    end
  end

  defp configured_period(name) do
    name = to_string(name)

    Enum.find_value(Dwarpal.Config.get([:usage, :periods]), :lifetime, fn {id, period} ->
      Atom.to_string(id) == name && period
    end)
  end
end
