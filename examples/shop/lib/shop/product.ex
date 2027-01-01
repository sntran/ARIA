defmodule Shop.Product do
  @moduledoc "One product, in a card with a declarative shadow root."

  use ARIA.Live

  alias Shop.Products

  # The router gives the parameters of the route.
  @impl ARIA.Live
  def init(%{params: %{"id" => id}}), do: id

  @impl ARIA.Live
  def channels(_id), do: ["products"]

  @impl ARIA.Live
  def submit(%{"more" => count}, id), do: change(id, count, 1)
  def submit(%{"less" => count}, id), do: change(id, count, -1)
  def submit(%{"count" => count}, id), do: change(id, count, 1)

  defp change(id, count, sign) do
    :ok = Products.add_stock(id, count, sign)
    id
  end

  @impl ARIA.Live
  def document(id, page) do
    case Products.get(id) do
      nil -> Shop.Layout.document("Not found", page)
      product -> Shop.Layout.document("#{product.name} (#{product.stock})", page, data(product))
    end
  end

  # The data for a search engine. The values are JSON, and they change with the page.
  defp data(product) do
    ~HTML"""
    <script type="application/ld+json">
      {
        "@context": "https://schema.org",
        "@type": "Product",
        "name": {{product.name}},
        "offers": {
          "@type": "Offer",
          "availability": {{if product.stock > 0, do: "https://schema.org/InStock", else: "https://schema.org/SoldOut"}},
          "inventoryLevel": {"@type": "QuantitativeValue", "value": {{product.stock}}}
        }
      }
    </script>
    """
  end

  @impl ARIA.Live
  def render(id) do
    product = Products.get(id)

    ~HTML"""
    <%= if product do %>{{card product}}<% else %><h1>Not found</h1><% end %>
    <a href="/products">All products</a>
    """
  end

  # A component is a function. Its shadow root has the look: the browser makes it from the
  # HTML, with no script. The text and the controls stay in the page.
  defp card(product) do
    ~HTML"""
    <product-card>
      <template shadowrootmode="open">
        <style>
          :host { display: grid; gap: 1rem; margin-block: 1rem; padding: 1rem; border: 1px solid; border-radius: .5rem }
          ::slotted(h1) { margin: 0 }
          .stock { display: flex; gap: .5rem; align-items: baseline }
        </style>
        <slot name="title"></slot>
        <div class="stock">In stock: <slot name="stock"></slot></div>
        <slot></slot>
        <details><summary>Delivery</summary>Two days.</details>
      </template>
      <h1 slot="title">{{product.name}}</h1>
      <output slot="stock" id="stock">{{product.stock}}</output>
      <div slot="stock">
        <button command="--less" commandfor="stock" value="1" aria-label="One less">-</button>
        <button command="--more" commandfor="stock" value="1" aria-label="One more">+</button>
      </div>
      <form method="post">
        <label>Quantity <input type="number" name="count" value="1" min="1" max="99"></label>
        <button>Add to the stock</button>
      </form>
    </product-card>
    """
  end
end
