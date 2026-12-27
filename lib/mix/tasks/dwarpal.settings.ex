defmodule Mix.Tasks.Dwarpal.Settings do
  @shortdoc "Lists or changes Dwarpal's runtime settings"

  @moduledoc """
  Reads and changes the runtime settings store (`Dwarpal.Settings`) from the
  command line, so an operator can flip a feature or retune a value without an
  IEx console. Config files still hold the defaults; this writes overrides.

      mix dwarpal.settings                      # list every key
      mix dwarpal.settings list                 # the same
      mix dwarpal.settings set audit.store_ip false
      mix dwarpal.settings set lockout.max_attempts 10
      mix dwarpal.settings unset audit.store_ip # back to the config default

  `set` takes `true`/`false` for a boolean key and a positive integer for an
  integer key; a value of the wrong type is refused. Only keys the store knows
  can be set (`mix dwarpal.config.check` lists them).

  The app and its repo are started so the store can be read and written, so a
  database must be reachable with the usual environment set.
  """
  use Mix.Task

  @usage """
  Usage:
    mix dwarpal.settings [list]
    mix dwarpal.settings set <key> <value>
    mix dwarpal.settings unset <key>\
  """

  @impl Mix.Task
  def run(args) do
    {_opts, argv} = OptionParser.parse!(args, strict: [])

    Mix.Task.run("app.config")

    unless Application.get_env(:dwarpal, :repo),
      do: Mix.raise("config :dwarpal, :repo is not set")

    Mix.Task.run("app.start")

    case argv do
      [] -> list()
      ["list"] -> list()
      ["set", key, value] -> set(key, value)
      ["unset", key] -> unset(key)
      other -> Mix.raise("unknown arguments #{inspect(other)}.\n\n#{@usage}")
    end
  end

  defp list do
    Mix.shell().info(format(Dwarpal.Settings.describe()))
  end

  defp set(key, raw) do
    ensure_known!(key)

    case parse(Dwarpal.Settings.type(key), raw) do
      {:ok, value} ->
        case Dwarpal.Settings.put(key, value) do
          {:ok, value} -> Mix.shell().info("set #{key} = #{inspect(value)}")
          {:error, reason} -> Mix.raise("could not set #{key}: #{error(reason)}")
        end

      :error ->
        Mix.raise("#{key} is #{Dwarpal.Settings.type(key)}; #{inspect(raw)} is not a valid value")
    end
  end

  defp unset(key) do
    ensure_known!(key)
    {:ok, default} = Dwarpal.Settings.delete(key)
    Mix.shell().info("unset #{key}; now the config default #{inspect(default)}")
  end

  defp ensure_known!(key) do
    unless Dwarpal.Settings.known?(key) do
      Mix.raise(
        "unknown setting #{inspect(key)}. Known keys:\n  " <>
          Enum.join(Dwarpal.Settings.keys(), "\n  ")
      )
    end
  end

  defp parse(:boolean, "true"), do: {:ok, true}
  defp parse(:boolean, "false"), do: {:ok, false}
  defp parse(:boolean, _other), do: :error

  defp parse(:pos_integer, raw) do
    case Integer.parse(raw) do
      {n, ""} when n > 0 -> {:ok, n}
      _ -> :error
    end
  end

  defp parse(type, raw) when type in [:string, :url], do: {:ok, raw}

  defp error({:unknown_key, key}), do: "unknown key #{inspect(key)}"
  defp error({:invalid_value, _key, value}), do: "invalid value #{inspect(value)}"

  defp format(describe) do
    width = Enum.reduce(describe, 0, fn row, acc -> max(acc, String.length(row.key)) end)

    Enum.map_join(describe, "\n", fn %{key: key, value: value, overridden?: over?} ->
      source = if over?, do: "override", else: "default"
      "  #{String.pad_trailing(key, width)}  =  #{inspect(value)}  (#{source})"
    end)
  end
end
