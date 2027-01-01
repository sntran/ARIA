defmodule Benchmark.Application do
  @moduledoc """
  Starts the data and the server. The variable `PORT` gives the port. The next port is the same
  server through a slow network.
  """

  use Application

  @impl Application
  def start(_type, _options) do
    endpoint = [
      server: true,
      http: [ip: :loopback, port: port(), thousand_island_options: [shutdown_timeout: 500]],
      secret_key_base: Base.encode64(:crypto.strong_rand_bytes(48))
    ]

    children = [
      {Phoenix.PubSub, name: Benchmark.PubSub},
      Benchmark.Products,
      Benchmark.Chat,
      {Benchmark.Endpoint, endpoint},
      {Benchmark.SlowNetwork, port()}
    ]

    Supervisor.start_link(children, strategy: :one_for_one)
  end

  def port, do: "PORT" |> System.get_env("4000") |> String.to_integer()
end
