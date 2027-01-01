defmodule Benchmark.Products do
  @moduledoc "1,000 products in a table of ETS. Each page reads it."

  use GenServer

  @count 1_000
  @words ~w(Green Black White Red Blue Mint Rose Lemon Ginger Jasmine)
  @kinds ~w(tea coffee juice water milk cocoa soda syrup honey sugar)

  def start_link([]), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "The products with `query` in the name, in the sequence of their number, or of `sort`."
  def list(query \\ "", sort \\ nil) do
    :counters.add(:persistent_term.get(__MODULE__), 1, 1)
    products = for {_id, product} <- :ets.tab2list(__MODULE__), do: product
    products = if query == "", do: products, else: Enum.filter(products, &(&1.name =~ query))
    if sort == "price", do: Enum.sort_by(products, &{&1.price, &1.id}), else: products
  end

  @doc "Adds one to the stock. The result is the product."
  def add_stock(id) do
    [{id, product}] = :ets.lookup(__MODULE__, String.to_integer(id))
    product = %{product | stock: product.stock + 1}
    :ets.insert(__MODULE__, {id, product})
    product
  end

  @doc "How many times a page read the list."
  def reads, do: :counters.get(:persistent_term.get(__MODULE__), 1)

  @impl GenServer
  def init([]) do
    :persistent_term.put(__MODULE__, :counters.new(1, []))
    :ets.new(__MODULE__, [:named_table, :public, :ordered_set, read_concurrency: true])

    for id <- 1..@count do
      name = "#{Enum.at(@words, rem(id, 10))} #{Enum.at(@kinds, rem(div(id, 10), 10))} #{id}"
      price = rem(id * 7_919, 900) + 100
      :ets.insert(__MODULE__, {id, %{id: id, name: name, price: price, stock: rem(id, 50)}})
    end

    {:ok, []}
  end
end
