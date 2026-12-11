defmodule Dwarpal.RateLimit.Store do
  @moduledoc """
  Where `Dwarpal.RateLimit` keeps its counters. Set it with
  `config :dwarpal, rate_limit_store: MyStore`.

  `hit/3` counts one request in the current window for `key` and says whether it
  is within `limit`. A shared store (Redis, Postgres) is needed when several
  nodes serve the same app; the default `Dwarpal.RateLimit.ETS` is per node.
  """

  @callback hit(key :: term(), window_ms :: pos_integer(), limit :: pos_integer()) ::
              {:allow, count :: pos_integer()} | {:deny, retry_after_ms :: pos_integer()}
end
