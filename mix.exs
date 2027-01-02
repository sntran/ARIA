defmodule ARIA.MixProject do
  use Mix.Project

  @repo_url "https://github.com/sntran/ARIA"
  @description "Accessible Rich Internet Applications for Elixir, with Web Standards."

  def project do
    [
      app: :aria,
      version: "0.1.0-dev",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      aliases: aliases(),
      description: @description,
      name: "ARIA",
      source_url: @repo_url,
      docs: [
        main: "readme",
        extras: [
          "README.md",
          "guides/accessibility.md",
          "guides/components.md",
          "guides/testing.md",
          "guides/liveview-templates.md",
          "CONTRIBUTING.md"
        ]
      ],
      package: [
        licenses: ["Apache-2.0"],
        links: %{"GitHub" => @repo_url},
        files: ~w(guides lib priv CHANGELOG.md LICENSE README.md mix.exs)
      ],
      test_coverage: [tool: ExCoveralls]
    ]
  end

  def application, do: [extra_applications: [:logger], mod: {ARIA.Application, []}]

  defp deps do
    [
      # The library uses parts of Web that are not in its last release.
      {:web, github: "sntran/web", branch: "main"},
      {:plug, "~> 1.16", optional: true},
      # The server of the example and of the tests.
      {:bandit, "~> 1.8", only: [:dev, :test]},
      {:stream_data, "~> 1.3", only: :test},
      # The templates `~H`: a page can use them, but the library does not need LiveView.
      {:phoenix_live_view, "~> 1.1", only: :test},
      # The TLA+ model checker, in Elixir. It checks the specifications in `tla/`, and
      # the conformance tests compare the code with them. The commit is fixed.
      {:accord,
       github: "sntran/accord",
       ref: "8de06a28c098800ccb57e203b8e199c9dec106d6",
       only: :test,
       runtime: false},
      {:excoveralls, "~> 0.18", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false}
    ]
  end

  def cli do
    [preferred_envs: [coveralls: :test, "coveralls.detail": :test, precommit: :test]]
  end

  defp aliases do
    [precommit: ["format", "credo --strict", "coveralls --warnings-as-errors"]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support", "examples/shop/lib"]
  defp elixirc_paths(_env), do: ["lib"]
end
