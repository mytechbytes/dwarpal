defmodule Dwarpal.ConfigHelpers do
  @moduledoc """
  Changes the global Dwarpal config for one test. Use only in tests that are
  not `async: true`; the config is global.
  """
  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "Deep-merges `overrides` into the current config for the rest of the test."
  def put_config(overrides) do
    original = Dwarpal.Config.get()
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    merged = Keyword.merge(original, overrides, fn _key, a, b -> merge(a, b) end)
    Dwarpal.Config.load!(merged)
  end

  defp merge(a, b) when is_list(a) and is_list(b) do
    if Keyword.keyword?(a) and Keyword.keyword?(b),
      do: Keyword.merge(a, b, fn _k, x, y -> merge(x, y) end),
      else: b
  end

  defp merge(_a, b), do: b
end
