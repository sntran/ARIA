defmodule Shop.Products do
  @moduledoc "The data of the example. Each change goes to all open pages."

  use Agent

  def start_link(names) do
    products = for {name, id} <- Enum.with_index(names, 1), into: %{}, do: {id, new(id, name)}
    Agent.start_link(fn -> {length(names) + 1, products} end, name: __MODULE__)
  end

  def get(id), do: Agent.get(__MODULE__, fn {_next, products} -> products[id] end)

  def search(text) do
    products = Agent.get(__MODULE__, fn {_next, products} -> Map.values(products) end)
    text = String.downcase(text)
    Enum.sort_by(for(p <- products, String.downcase(p.name) =~ text, do: p), & &1.id)
  end

  def add(name),
    do: change(fn {next, products} -> {next + 1, Map.put(products, next, new(next, name))} end)

  def add_stock(id, count) do
    change(fn
      {next, %{^id => product} = products} ->
        {next, %{products | id => %{product | stock: max(product.stock + count, 0)}}}

      deleted ->
        deleted
    end)
  end

  def delete(id), do: change(fn {next, products} -> {next, Map.delete(products, id)} end)

  defp new(id, name), do: %{id: id, name: name, stock: 5}

  defp change(change) do
    :ok = Agent.update(__MODULE__, change)
    channel = Web.BroadcastChannel.new("products")
    Web.BroadcastChannel.post_message(channel, :changed)
    Web.BroadcastChannel.close(channel)
  end
end

defmodule Shop.Layout do
  @moduledoc "The document around each page of the example."

  import ARIA.Template

  def document(title, page) do
    ~HTML"""
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <title><%= title title %></title>
        <script type="importmap">{"imports": {"islands/": "/islands/"}}</script>
        <script type="module" src="/aria/live.js"></script>
        <script type="module" src="/aria/islands.js"></script>
      </head>
      <body><%= page %></body>
    </html>
    """
  end
end

defmodule Shop.List do
  @moduledoc "The list of the products, with a search and two forms."

  use ARIA.Live

  alias Shop.Products
  alias Web.URL
  alias Web.URLSearchParams

  # The state of a page starts with its URL: a link and a reload give the same page.
  @impl ARIA.Live
  def state(%{url: url}),
    do: %{q: URLSearchParams.get(URL.search_params(url), "q") || "", error: ""}

  @impl ARIA.Live
  def channels(_state), do: ["products"]

  @impl ARIA.Live
  def submit(%{"more" => id}, state), do: done(Products.add_stock(id(id), 1), state)
  def submit(%{"less" => id}, state), do: done(Products.add_stock(id(id), -1), state)
  def submit(%{"delete" => id}, state), do: done(Products.delete(id(id)), state)
  def submit(%{"action" => "add", "name" => ""}, state), do: %{state | error: "Write a name."}
  def submit(%{"action" => "add", "name" => name}, state), do: done(Products.add(name), state)

  defp done(:ok, state), do: %{state | error: ""}
  defp id(text), do: String.to_integer(text)

  @impl ARIA.Live
  def document(_state, page), do: Shop.Layout.document("Products", page)

  @impl ARIA.Live
  def render(state) do
    ~HTML"""
    <h1>Products</h1>
    <form>
      <input name="q" value="<%= initial state.q %>" aria-label="Search">
      <button>Search</button>
    </form>
    <form method="post">
      <table><tbody><%= list "rows", Enum.map(Products.search(state.q), &row/1) %></tbody></table>
    </form>
    <form method="post">
      <input name="name" aria-label="Name">
      <button name="action" value="add">Add</button>
      <output><%= place "error", state.error %></output>
    </form>
    """
  end

  defp row(product) do
    place("row-#{product.id}", ~HTML"""
    <tr>
      <td><a href="/products/<%= product.id %>"><%= product.name %></a></td>
      <td><%= place "stock-#{product.id}", product.stock %></td>
      <td>
        <button name="less" value="<%= product.id %>">-</button>
        <button name="more" value="<%= product.id %>">+</button>
        <button type="button" command="show-modal" commandfor="delete-<%= product.id %>">Delete</button>
        <dialog id="delete-<%= product.id %>">
          Delete <%= product.name %>?
          <button type="button" command="close" commandfor="delete-<%= product.id %>">Keep</button>
          <button name="delete" value="<%= product.id %>">Delete</button>
        </dialog>
      </td>
    </tr>
    """)
  end
end

defmodule Shop.Product do
  @moduledoc "One product, with an island that selects a quantity."

  use ARIA.Live

  alias Shop.Products

  # The router gives the parameters of the route.
  @impl ARIA.Live
  def state(%{params: %{"id" => id}}), do: String.to_integer(id)

  @impl ARIA.Live
  def channels(_id), do: ["products"]

  @impl ARIA.Live
  def submit(%{"more" => count}, id), do: change(id, String.to_integer(count))
  def submit(%{"less" => count}, id), do: change(id, -String.to_integer(count))

  defp change(id, count) do
    Products.add_stock(id, count)
    id
  end

  @impl ARIA.Live
  def document(id, page),
    do: Shop.Layout.document((Products.get(id) || %{name: "Not found"}).name, page)

  @impl ARIA.Live
  def render(id) do
    if product = Products.get(id), do: product(product), else: not_found()
  end

  defp not_found do
    ~HTML"""
    <h1>Not found</h1>
    <a href="/products">All products</a>
    """
  end

  defp product(product) do
    ~HTML"""
    <h1><%= product.name %></h1>
    <p id="stock">
      Stock: <%= place "stock", product.stock %>
      <button command="--less" commandfor="stock" value="1">-</button>
      <button command="--more" commandfor="stock" value="1">+</button>
    </p>
    <quantity-picker>In stock: <%= place "picker", product.stock %></quantity-picker>
    <a href="/products">All products</a>
    """
  end
end

defmodule Shop do
  @moduledoc "The router of the example."

  use Plug.Router

  plug(Plug.Static, at: "/islands", from: Path.expand("islands", __DIR__))
  plug(:match)
  plug(:dispatch)

  get("/aria/:file", to: ARIA)
  match("/products", to: Shop.List)
  match("/products/:id", to: Shop.Product)
  match(_, do: send_resp(conn, 404, "Not Found"))
end
