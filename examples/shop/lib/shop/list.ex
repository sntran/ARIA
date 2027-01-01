defmodule Shop.List do
  @moduledoc "The list of the products, with a search and two forms."

  use ARIA.Live

  alias Shop.Products
  alias Web.URL
  alias Web.URLSearchParams

  # The state of a page starts with its URL: a link and a reload give the same page.
  @impl ARIA.Live
  def init(%{url: url}),
    do: %{q: URLSearchParams.get(URL.search_params(url), "q") || "", error: ""}

  @impl ARIA.Live
  def channels(_state), do: ["products"]

  @impl ARIA.Live
  def submit(%{"more" => id}, state), do: done(Products.add_stock(id, "1"), state)
  def submit(%{"less" => id}, state), do: done(Products.add_stock(id, "1", -1), state)
  def submit(%{"delete" => id}, state), do: done(Products.delete(id), state)

  # After a new product, the form is empty. After an error, it keeps the name.
  def submit(%{"action" => "add", "name" => name}, state) do
    case done(Products.add(name), state) do
      %{error: ""} = state -> {:reset, state}
      state -> state
    end
  end

  defp done(:ok, state), do: %{state | error: ""}
  defp done(error, state), do: %{state | error: error}

  @impl ARIA.Live
  def document(_state, page), do: Shop.Layout.document("Products", page)

  @impl ARIA.Live
  def render(state) do
    ~HTML"""
    <h1>Products</h1>
    <form>
      <input name="q" value="{{initial state.q}}" aria-label="Search">
      <button>Search</button>
    </form>
    <form method="post">
      <table><tbody>{{Enum.map(Products.search(state.q), &row/1)}}</tbody></table>
    </form>
    <form method="post">
      <input name="name" aria-label="Name" maxlength="40">
      <button name="action" value="add">Add</button>
      <output>{{state.error}}</output>
    </form>
    """
  end

  defp row(product) do
    ~HTML"""
    <tr id="product-{{product.id}}">
      <td><a href="/products/{{product.id}}">{{product.name}}</a></td>
      <td>{{product.stock}}</td>
      <td>
        <button name="less" value="{{product.id}}">-</button>
        <button name="more" value="{{product.id}}">+</button>
        <button type="button" command="show-modal" commandfor="delete-{{product.id}}">Delete</button>
        <dialog id="delete-{{product.id}}">
          Delete {{product.name}}?
          <button type="button" command="close" commandfor="delete-{{product.id}}">Keep</button>
          <button name="delete" value="{{product.id}}">Delete</button>
        </dialog>
      </td>
    </tr>
    """
  end
end
