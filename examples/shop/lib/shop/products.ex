defmodule Shop.Products do
  @moduledoc "The data of the shop. Each change goes to all open pages."

  use Agent

  # Each visitor can change the shop: the limits keep it small.
  @products 30
  @name 40
  @stock 999

  def start_link(names) do
    products = for {name, id} <- Enum.with_index(names, 1), into: %{}, do: {id, new(id, name)}
    Agent.start_link(fn -> {length(names) + 1, products} end, name: __MODULE__)
  end

  @doc "The product of an identifier in a URL, or `nil`."
  def get(id) do
    Agent.get(__MODULE__, fn {_next, products} -> products[number(id)] end)
  end

  def search(text) do
    products = Agent.get(__MODULE__, fn {_next, products} -> Map.values(products) end)
    text = String.downcase(text)
    Enum.sort_by(for(p <- products, String.downcase(p.name) =~ text, do: p), & &1.id)
  end

  @doc "Adds a product. The result is `:ok`, or the reason as a text."
  def add(""), do: "Write a name."

  def add(name) do
    change(fn
      {_next, products} = full when map_size(products) >= @products ->
        {"The shop is full.", full}

      {next, products} ->
        product = new(next, String.slice(name, 0, @name))
        {:ok, {next + 1, Map.put(products, next, product)}}
    end)
  end

  @doc "Changes the stock. The user can send each text as the count."
  def add_stock(id, count, sign \\ 1) do
    {id, count} = {number(id), sign * number(count)}

    change(fn
      {next, %{^id => product} = products} ->
        stock = (product.stock + count) |> max(0) |> min(@stock)
        {:ok, {next, %{products | id => %{product | stock: stock}}}}

      deleted ->
        {:ok, deleted}
    end)
  end

  def delete(id) do
    change(fn {next, products} -> {:ok, {next, Map.delete(products, number(id))}} end)
  end

  defp new(id, name), do: %{id: id, name: name, stock: 5}

  defp number(text) do
    case Integer.parse(text) do
      {number, ""} when number in 0..999_999 -> number
      _other -> 0
    end
  end

  defp change(change) do
    answer = Agent.get_and_update(__MODULE__, change)
    channel = Web.BroadcastChannel.new("products")
    Web.BroadcastChannel.post_message(channel, :changed)
    Web.BroadcastChannel.close(channel)
    answer
  end
end
