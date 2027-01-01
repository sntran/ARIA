defmodule Shop.Application do
  @moduledoc "Starts the data and the server. The variable `PORT` gives the port."

  use Application

  @impl Application
  def start(_type, _options) do
    port = "PORT" |> System.get_env("4000") |> String.to_integer()

    # An open page is a connection with no end: a stop of the server does not wait for it.
    options = [shutdown_timeout: 500]

    children = [
      {Shop.Products, ["Green tea", "Black tea", "Coffee"]},
      {Bandit, plug: Shop, ip: :loopback, port: port, thousand_island_options: options}
    ]

    Supervisor.start_link(children, strategy: :one_for_one)
  end
end
