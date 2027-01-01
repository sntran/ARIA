defmodule Benchmark.WithAria.Products do
  @moduledoc false
  use ARIA.Live

  alias Benchmark.Products
  alias Web.URL
  alias Web.URLSearchParams

  @impl ARIA.Live
  def init(%{url: url}) do
    search = URL.search_params(url)
    %{query: URLSearchParams.get(search, "q") || "", sort: URLSearchParams.get(search, "sort")}
  end

  @impl ARIA.Live
  def submit(%{"more" => id}, state) do
    Products.add_stock(id)
    state
  end

  @impl ARIA.Live
  def document(_state, page), do: Benchmark.Layout.document("Products", page)

  @impl ARIA.Live
  def render(state) do
    ~HTML"""
    <main>
      <h1>Products</h1>
      <search>
        <form>
          <label>Search <input type="search" name="q" value="{{initial(state.query)}}"></label>
        </form>
      </search>
      <p><a href="/aria/products?sort=price">Sort by price</a></p>
      <form method="post">
        <table aria-label="Products">
          <thead>
            <tr><th scope="col">Number</th><th scope="col">Name</th><th scope="col">Price</th><th scope="col">Stock</th><td></td></tr>
          </thead>
          <tbody>{{for product <- Products.list(state.query, state.sort), do: row(product)}}</tbody>
        </table>
      </form>
    </main>
    """
  end

  defp row(product) do
    ~HTML"""
    <tr id="product-{{product.id}}">
      <td>{{product.id}}</td>
      <th scope="row">{{product.name}}</th>
      <td>{{product.price}}</td>
      <td>{{product.stock}}</td>
      <td><button name="more" value="{{product.id}}" aria-label="Add one {{product.name}}">+</button></td>
    </tr>
    """
  end
end
