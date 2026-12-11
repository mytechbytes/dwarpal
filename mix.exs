defmodule Dwarpal.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/mytechbytes/dwarpal"

  def project do
    [
      app: :dwarpal,
      version: @version,
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      test_coverage: [tool: ExCoveralls],
      description: "Identity, workspaces (tenants), roles and data isolation for Phoenix apps.",
      package: package(),
      docs: docs(),
      source_url: @source_url
    ]
  end

  def cli do
    [
      preferred_envs: [
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.html": :test,
        "coveralls.json": :test
      ]
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {Dwarpal.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:ecto_sql, "~> 3.12"},
      {:postgrex, ">= 0.0.0"},
      {:nimble_options, "~> 1.1"},
      {:argon2_elixir, "~> 4.1"},
      {:swoosh, "~> 1.17"},
      {:assent, "~> 0.3"},
      {:req, "~> 0.5"},
      {:telemetry, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:oban, "~> 2.19", optional: true},
      {:igniter, "~> 0.6", optional: true},
      {:phoenix, "~> 1.8"},
      {:phoenix_live_view, "~> 1.1"},
      {:excoveralls, "~> 0.18", only: :test},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib priv mix.exs README.md LICENSE)
    ]
  end

  defp docs do
    [main: "Dwarpal", source_ref: "v#{@version}"]
  end
end
