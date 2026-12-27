defmodule Dwarpal.RateLimit do
  @moduledoc """
  Rate limits per IP address and per email or user (SE-01).

  Limits are set under `config :dwarpal, rate_limits: [sign_in: {5, :minute}]`.
  The defaults are `sign_in: {5, :minute}`, `magic_link: {3, :minute}`,
  `reset_password: {3, :minute}`, `invite: {20, :hour}` and
  `bulk_invite: {200, :hour}` (people invited by CSV, per workspace).

  Dwarpal checks them in `Dwarpal.Accounts.authenticate/3`,
  `request_login_link/3`, `request_password_reset/3` and
  `Dwarpal.Invitations.invite/4`. Check your own with `check/2`:

      case Dwarpal.RateLimit.check(:export, user: user.id, ip: ip) do
        :ok -> export()
        {:error, {:rate_limited, seconds}} -> "Try again in \#{seconds} seconds"
      end

  The count for each key is kept apart, so one address trying many accounts and
  many addresses trying one account are both held back. An action with no limit
  in config is never limited.

  The IP address is the connection's `remote_ip`. Behind a proxy, set it first
  with `Dwarpal.Plug.ClientIP`, or every visitor shares the proxy's address.
  """

  alias Dwarpal.Telemetry

  @defaults [
    sign_in: {5, :minute},
    magic_link: {3, :minute},
    reset_password: {3, :minute},
    invite: {20, :hour},
    test_email: {5, :hour},
    bulk_invite: {200, :hour},
    api_key: {120, :minute}
  ]

  @type result :: :ok | {:error, {:rate_limited, retry_after_seconds :: pos_integer()}}

  @doc """
  Counts one request against `action` for each key given (`ip:`, `email:`,
  `user:`, or any other name) and returns `:ok` or how long to wait. Keys that
  are `nil` are skipped.
  """
  @spec check(atom(), keyword()) :: result()
  def check(action, keys) when is_atom(action) and is_list(keys) do
    case limit(action) do
      nil -> :ok
      {count, unit} -> hit_all(action, keys, count, unit_ms(unit))
    end
  end

  @doc "The `{count, unit}` limit of an action, or `nil`."
  @spec limit(atom()) :: {pos_integer(), atom()} | nil
  def limit(action) do
    configured = Dwarpal.Config.get(:rate_limits)
    Keyword.get(configured, action, Keyword.get(@defaults, action))
  end

  defp hit_all(action, keys, count, window_ms) do
    store = Dwarpal.Config.get(:rate_limit_store)

    denied =
      for {dimension, value} <- keys, value != nil, reduce: [] do
        acc ->
          case store.hit({action, dimension, normalize(value)}, window_ms, count) do
            {:allow, _} ->
              acc

            {:deny, retry_ms} ->
              Telemetry.count([:rate_limit, :exceeded], %{action: action, dimension: dimension})
              [retry_ms | acc]
          end
      end

    case denied do
      [] -> :ok
      waits -> {:error, {:rate_limited, waits |> Enum.max() |> div(1000) |> Kernel.+(1)}}
    end
  end

  defp normalize(value) when is_binary(value), do: value |> String.trim() |> String.downcase()
  defp normalize(value), do: value

  defp unit_ms(:second), do: 1_000
  defp unit_ms(:minute), do: 60_000
  defp unit_ms(:hour), do: 3_600_000
  defp unit_ms(:day), do: 86_400_000
end
