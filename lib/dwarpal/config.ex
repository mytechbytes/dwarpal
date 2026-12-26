defmodule Dwarpal.Config do
  @moduledoc """
  Configuration schema, validation and access for Dwarpal.

  Every behaviour is set under `config :dwarpal` in the host app (CF-01) and
  validated once at boot with `NimbleOptions` (CF-02). A wrong key or value
  stops startup with a message naming the offending key.

  ## Secrets

  Secrets such as the Google and Microsoft client secrets are read only from
  the application environment at runtime, so they belong in
  `config/runtime.exs` and are never compiled in (CF-03). Dwarpal itself never
  uses `Application.compile_env/3`.

  ## Options

  #{NimbleOptions.docs(Dwarpal.Config.Schema.definition())}
  """

  alias Dwarpal.Config.Schema

  require Logger

  @persistent_key {__MODULE__, :config}

  @doc "Returns the option schema."
  @spec schema() :: keyword()
  def schema, do: Schema.definition()

  @doc """
  Validates `opts` against the schema and returns the config with defaults
  applied.
  """
  @spec validate(keyword()) :: {:ok, keyword()} | {:error, NimbleOptions.ValidationError.t()}
  def validate(opts) when is_list(opts) do
    with {:ok, validated} <- NimbleOptions.validate(opts, Schema.definition()),
         :ok <- Schema.cross_validate(validated, opts) do
      {:ok, validated}
    end
  end

  @doc "Like `validate/1` but raises `ArgumentError` with a clear message."
  @spec validate!(keyword()) :: keyword()
  def validate!(opts) do
    case validate(opts) do
      {:ok, validated} ->
        validated

      {:error, %NimbleOptions.ValidationError{} = error} ->
        raise ArgumentError, "invalid :dwarpal configuration: " <> Exception.message(error)
    end
  end

  @doc """
  Reads `config :dwarpal` from the application environment, validates it and
  stores the result for fast reads. Called when the Dwarpal application
  starts.
  """
  @spec load!() :: keyword()
  def load!(opts \\ Application.get_all_env(:dwarpal)) do
    validated = validate!(opts)
    :persistent_term.put(@persistent_key, validated)
    warn_unused(validated)
    validated
  end

  @doc "Returns the whole validated config."
  @spec get() :: keyword()
  def get do
    case :persistent_term.get(@persistent_key, nil) do
      nil -> load!()
      config -> config
    end
  end

  @doc """
  Returns one value, by key or by a path of keys.

      Dwarpal.Config.get(:repo)
      Dwarpal.Config.get([:workspace, :label])
  """
  @spec get(atom() | [atom()]) :: term()
  def get(key) when is_atom(key), do: get([key])
  def get(path) when is_list(path), do: get_in(get(), path)

  # Accepted, so apps can be configured ahead, but nothing reads them yet (CF-12).
  defp warn_unused(config) do
    if config[:identity][:mode] == :shared do
      Logger.warning(
        "Dwarpal: identity: [mode: :shared] has no effect yet; each app keeps its own accounts"
      )
    end

    if config[:auth][:transports] != [:cookie] do
      Logger.warning(
        "Dwarpal: auth: [transports: ...] has no effect yet; to accept bearer tokens, " <>
          "add the fetch_api_token plug to the pipeline"
      )
    end
  end
end
