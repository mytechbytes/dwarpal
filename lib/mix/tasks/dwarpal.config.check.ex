defmodule Mix.Tasks.Dwarpal.Config.Check do
  @shortdoc "Prints the effective Dwarpal config and runtime settings, secrets masked"

  @moduledoc """
  Prints what Dwarpal is actually running with (CF-11), so you can check a
  deployment's configuration without guessing.

      mix dwarpal.config.check

  Two sections are printed:

    * **Configuration** — `config :dwarpal` after validation and defaults, the
      way `Dwarpal.Config` sees it. Secret values (client secrets, access keys,
      encryption keys, tokens) are shown as `***`.
    * **Runtime settings** — every key that can be overridden at runtime
      (`Dwarpal.Settings`), its effective value, and whether that value is a
      database override or the config default. Reading overrides needs the
      app's repo, so the app is started; if it cannot start (no database
      reachable), the configuration is still printed and this section says so.

  Nothing is changed; the task only reads.
  """
  use Mix.Task

  @mask "***"

  @impl Mix.Task
  def run(args) do
    {_opts, _argv} = OptionParser.parse!(args, strict: [])

    Mix.Task.run("app.config")

    unless Application.get_env(:dwarpal, :repo),
      do: Mix.raise("config :dwarpal, :repo is not set")

    Mix.shell().info(format_config(Dwarpal.Config.get()))

    case ensure_started() do
      :ok ->
        Mix.shell().info(format_settings(Dwarpal.Settings.describe()))

      {:error, reason} ->
        Mix.shell().info("\nRuntime settings (Dwarpal.Settings)\n\n  unavailable: #{reason}")
    end
  end

  @doc false
  def format_config(config) do
    "Dwarpal configuration (effective)\n\n" <>
      inspect(mask(config), pretty: true, limit: :infinity)
  end

  @doc false
  def format_settings(describe) do
    width = Enum.reduce(describe, 0, fn row, acc -> max(acc, String.length(row.key)) end)

    rows =
      Enum.map_join(describe, "\n", fn %{
                                         key: key,
                                         value: value,
                                         default: default,
                                         overridden?: over?
                                       } ->
        source = if over?, do: "override; default #{inspect(default)}", else: "default"
        "  #{String.pad_trailing(key, width)}  =  #{inspect(value)}  (#{source})"
      end)

    "\nRuntime settings (Dwarpal.Settings)\n\n" <> rows
  end

  # Starts the app (and its repo) so overrides can be read. Best-effort: a
  # missing database should not stop the config from printing.
  defp ensure_started do
    case Mix.Task.run("app.start") do
      {:error, reasons} -> {:error, inspect(reasons)}
      _ -> :ok
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  # Masks secret string values by key name. A group key such as `password:`
  # holds a keyword list, not a string, so it is never masked.
  defp mask(list) when is_list(list) do
    if Keyword.keyword?(list) do
      Enum.map(list, fn {key, value} ->
        {key, if(secret?(key, value), do: @mask, else: mask(value))}
      end)
    else
      Enum.map(list, &mask/1)
    end
  end

  defp mask(%_struct{} = value), do: value
  defp mask(%{} = map), do: Map.new(map, fn {key, value} -> {key, mask(value)} end)
  defp mask(value), do: value

  defp secret?(key, value) when is_binary(value) do
    name = Atom.to_string(key)

    String.contains?(name, "secret") or String.contains?(name, "password") or
      String.ends_with?(name, "_key") or String.ends_with?(name, "_token")
  end

  # A list of keys is masked whole.
  defp secret?(:previous_encryption_keys, [_ | _]), do: true

  defp secret?(_key, _value), do: false
end
