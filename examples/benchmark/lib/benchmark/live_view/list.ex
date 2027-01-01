defmodule Benchmark.WithLiveView.List do
  @moduledoc false
  # The products page with a usual list, not a stream: the process keeps the rows, and compares
  # each one by its `:key`. The code of this page has the same form as the one of ARIA.
  use Phoenix.LiveView

  alias Benchmark.Products

  @impl Phoenix.LiveView
  def mount(_params, _session, socket), do: {:ok, assign(socket, page_title: "Products")}

  @impl Phoenix.LiveView
  def handle_params(params, _url, socket) do
    {:noreply, list(assign(socket, query: params["q"] || "", sort: params["sort"]))}
  end

  defp list(%{assigns: assigns} = socket),
    do: assign(socket, products: Products.list(assigns.query, assigns.sort))

  @impl Phoenix.LiveView
  def handle_event("search", %{"q" => query}, socket),
    do: {:noreply, push_patch(socket, to: "/live_view/list?" <> URI.encode_query(q: query))}

  def handle_event("more", %{"id" => id}, socket) do
    Products.add_stock(id)
    {:noreply, list(socket)}
  end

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
      <p><.link patch="/live_view/list?sort=price">Sort by price</.link></p>
      <table aria-label="Products">
        <thead>
          <tr><th scope="col">Number</th><th scope="col">Name</th><th scope="col">Price</th><th scope="col">Stock</th><td></td></tr>
        </thead>
        <tbody id="products">
          <tr :for={product <- @products} :key={product.id} id={"products-#{product.id}"}>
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
