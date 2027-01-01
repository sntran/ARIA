# Two pages that show each change at once. Usage: mix run examples/shop.exs [port]
Code.require_file("shop.ex", __DIR__)
port = System.argv() |> List.first("4000") |> String.to_integer()

{:ok, _supervisor} =
  Supervisor.start_link(
    [
      {Shop.Products, ["Green tea", "Black tea", "Coffee"]},
      {Bandit, plug: Shop, ip: :loopback, port: port, startup_log: false}
    ],
    strategy: :one_for_one
  )

IO.puts("Open http://localhost:#{port}/products in two windows. Stop with Ctrl+C, two times.")
Process.sleep(:infinity)
