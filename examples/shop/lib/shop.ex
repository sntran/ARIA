defmodule Shop do
  @moduledoc "The router of the shop."

  use Plug.Router

  plug(:match)
  plug(:dispatch)

  get("/aria/:file", to: ARIA)
  get("/", do: conn |> put_resp_header("location", "/products") |> send_resp(302, ""))
  match("/products", to: Shop.List)
  match("/products/:id", to: Shop.Product)
  match(_, do: send_resp(conn, 404, "Not Found"))
end
