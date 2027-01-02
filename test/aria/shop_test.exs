defmodule ARIA.ShopTest do
  # The shop of `examples/shop`, as its users see it. Each test is for a browser with the
  # script, and for one with no script.
  use ExUnit.Case, async: true

  import ARIA.Test

  setup do
    start_supervised!({Shop.Products, ["Green tea", "Black tea", "Coffee"]})
    :ok
  end

  # The names of the products in the table.
  defp names(page), do: for(row <- all(page, "rowheader"), do: row.text)

  # The number in the row of a product.
  defp stock(page, name) do
    [number, _buttons] = page |> within("row", ~r/^#{name}/) |> all("cell")
    number.text
  end

  for script <- [true, false] do
    describe "with script: #{script}," do
      @options [script: script]

      test "a click changes the stock, also in the page of a different user" do
        page = open(Shop, "/products", @options)
        other = open(Shop, "/products")
        click(page, "button", "Add one Green tea")
        click(page, "button", "Add one Green tea")
        click(page, "button", "Remove one Coffee")
        assert {stock(page, "Green tea"), stock(page, "Coffee")} == {"7", "4"}
        assert_has(other, "row", ~r/^Green tea 7/)
      end

      test "a search, a new product, and its fault" do
        page = open(Shop, "/products", @options)
        fill(page, "Search", "tea")
        click(page, "button", "Search")
        assert url(page) == "/products?q=tea"
        assert names(page) == ["Green tea", "Black tea"]

        click(page, "button", "Add")
        assert text(page, "status") == "Write a name."
        fill(page, "New product", "<b>White</b> tea")
        enter(page, "New product")
        assert text(page, "status") == ""
        assert value(page, "New product") == ""
        assert List.last(names(page)) == "<b>White</b> tea"
      end

      test "a question before a product goes away" do
        page = open(Shop, "/products", @options)

        for {answer, names} <- [
              {"Keep", ["Green tea", "Black tea", "Coffee"]},
              {"Delete", ["Green tea", "Coffee"]}
            ] do
          click(page, "button", "Delete Black tea")
          page |> within("dialog", "Delete Black tea?") |> click("button", answer)
          refute_has(page, "dialog")
          assert names(page) == names
        end
      end

      test "the page of a product" do
        page = open(Shop, "/", @options)
        assert url(page) == "/products"
        click(page, "link", "Green tea")
        assert title(page) == "Green tea (5)"
        assert url(page) == "/products/1"
        click(page, "link", "All products")
        assert title(page) == "Products"
        assert title(open(Shop, "/products/7", @options)) == "Not found"
      end
    end
  end
end
