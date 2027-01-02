defmodule Board.MixProject do
  use Mix.Project

  def project do
    [
      app: :board,
      version: "0.1.0",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      aliases: ["assets.build": ["compile", "tailwind board --minify"]],
      deps: deps()
    ]
  end

  def application, do: [extra_applications: [:logger], mod: {Board.Application, []}]

  # The client for a browser is the one of the tests of ARIA.
  defp elixirc_paths(:test), do: ["lib", Path.expand("../../test/support/browser", __DIR__)]
  defp elixirc_paths(_env), do: ["lib"]

  defp deps do
    [
      {:aria, path: "../.."},
      {:plug, "~> 1.16"},
      {:bandit, "~> 1.8"},
      # Tailwind CSS in one file, with no Node.js. It is not in the release.
      {:tailwind, github: "sntran/tailwind.com", tag: "v0.7.0", runtime: false}
    ]
  end
end
