defmodule Benchmark.WithLiveView.Products do
  @moduledoc false
  # The list is a stream: the process does not keep it, and a click sends one row.
  use Phoenix.LiveView

  alias Benchmark.Products

  @impl Phoenix.LiveView
  def mount(_params, _session, socket), do: {:ok, assign(socket, page_title: "Products")}

  @impl Phoenix.LiveView
  def handle_params(params, _url, socket) do
    query = params["q"] || ""
    products = Products.list(query, params["sort"])
    {:noreply, socket |> assign(query: query) |> stream(:products, products, reset: true)}
  end

  @impl Phoenix.LiveView
  def handle_event("search", %{"q" => query}, socket),
    do: {:noreply, push_patch(socket, to: "/live_view/products?" <> URI.encode_query(q: query))}

  def handle_event("more", %{"id" => id}, socket),
    do: {:noreply, stream_insert(socket, :products, Products.add_stock(id))}

  @impl Phoenix.LiveView
  def render(assigns) do
    ~H"""
    <main>
      <h1>Products</h1>
      <search>
        <form phx-change="search" phx-submit="search">
          <label>Search <input type="search" name="q" value={@query}></label>
        </form>
      </search>
      <p><.link patch="/live_view/products?sort=price">Sort by price</.link></p>
      <table aria-label="Products">
        <thead>
          <tr><th scope="col">Number</th><th scope="col">Name</th><th scope="col">Price</th><th scope="col">Stock</th><td></td></tr>
        </thead>
        <tbody id="products" phx-update="stream">
          <tr :for={{id, product} <- @streams.products} id={id}>
            <td>{product.id}</td>
            <th scope="row">{product.name}</th>
            <td>{product.price}</td>
            <td>{product.stock}</td>
            <td><button phx-click="more" phx-value-id={product.id} aria-label={"Add one #{product.name}"}>+</button></td>
          </tr>
        </tbody>
      </table>
    </main>
    """
  end
end
