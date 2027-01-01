defmodule Benchmark.MixProject do
  use Mix.Project

  def project do
    [
      app: :benchmark,
      version: "0.1.0",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application, do: [extra_applications: [:logger], mod: {Benchmark.Application, []}]

  # Both libraries run as in production.
  def cli, do: [preferred_envs: [benchmark: :prod]]

  defp deps do
    [
      {:aria, path: "../.."},
      {:bandit, "~> 1.8"},
      {:phoenix, "~> 1.8"},
      {:phoenix_live_view, "~> 1.2"}
    ]
  end
end
