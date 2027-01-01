defmodule Shop.MixProject do
  use Mix.Project

  def project do
    [
      app: :shop,
      version: "0.1.0",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      deps: [{:aria, path: "../.."}, {:plug, "~> 1.16"}, {:bandit, "~> 1.8"}]
    ]
  end

  def application, do: [extra_applications: [:logger], mod: {Shop.Application, []}]
end
