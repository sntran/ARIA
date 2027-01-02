defmodule ARIA.Browser.ShopTest do
  # The shop in a browser. The pages `a` and `b` are two users.
  use ARIA.Test.BrowserCase

  @names ["Green tea", "Black tea", "Coffee"]

  # A browser with no `streamAppendHTMLUnsafe()` gets the changes in a different way.
  for {title, without} <- [
        {"with the last methods", []},
        {"with no streamAppendHTMLUnsafe()", ["Element.prototype.streamAppendHTMLUnsafe"]}
      ] do
    describe title do
      setup do
        start_supervised!({Shop.Products, @names})
        serve(Shop, without: unquote(without))
      end

      test "a click changes the two pages, and keeps the focus and the text", %{url: url} do
        {a, b} = open_two(url)
        fill(a, {"textbox", "New product"}, "half typed")
        for _click <- 1..2, do: click(a, {"button", "Add one Green tea"})
        for page <- [a, b], do: soon(page, stock(1, 7))
        assert eval(a, "document.activeElement.ariaLabel") == "Add one Green tea"
        assert eval(a, "$('[name=name]').value") == "half typed"
        stays([a, b])
      end

      test "rows come and go, and each text is escaped", %{url: url} do
        {a, b} = open_two(url)
        fill(a, {"searchbox", "Search"}, "coffee")
        soon(a, "$$('tbody tr').length === 1 && location.search === '?q=coffee'")

        evil = "<img src=x onerror=bad=1> coffee <?end>"
        add(b, evil)
        soon(a, "$$('tbody tr').length === 2")
        assert eval(a, "$('tbody tr:last-of-type th').innerText") == evil
        assert eval(a, "[typeof bad, document.images.length]") == ["undefined", 0]
        add(b, "milk")
        soon(b, "$('tbody tr:last-of-type th').innerText === 'milk'")

        for name <- ["milk", evil], do: delete(b, name)
        soon(a, "$$('tbody tr').length === 1")
        soon(b, "$$('tbody tr').length === 3")

        fill(a, {"searchbox", "Search"}, "")
        soon(a, "$$('tbody tr').length === 3")
        click(b, {"button", "Remove one Coffee"})
        soon(a, stock(3, 4))
        stays([a, b])
      end

      test "an error is only in the page of its user", %{url: url} do
        {a, b} = open_two(url)
        add(b, "")
        soon(b, "$('output').innerText === 'Write a name.'")
        assert eval(a, "$('output').innerText") == ""
        add(b, "water")
        soon(b, "$('output').innerText === '' && $$('tbody tr').length === 4")
        assert eval(b, "$('[name=name]').value") == ""
        stays([a, b])
      end

      test "a link, Back, and Forward keep the page", %{url: url} do
        {a, b} = open_two(url)
        fill(a, {"searchbox", "Search"}, "tea")
        soon(a, "$$('tbody tr').length === 2")
        entries = eval(a, "history.length")

        click(a, {"link", "Black tea"})
        soon(a, "$('h1').textContent === 'Black tea' && document.title === 'Black tea (5)'")
        assert eval(a, "location.pathname") == "/products/2"
        soon(a, "document.activeElement === document.body")
        assert eval(a, "history.length") == entries + 1

        click(a, {"button", "One more"})
        for page <- [a, b], do: soon(page, "document.body.innerText.includes('6')")
        click(b, {"button", "Remove one Black tea"})
        soon(a, "$('#stock').textContent === '5'")

        eval(a, "history.back()")
        soon(a, "$('h1').textContent === 'Products' && $$('tbody tr').length === 2")
        soon(a, "location.search === '?q=tea' && $('[name=q]').value === 'tea'")
        assert eval(a, "document.title") == "Products"
        eval(a, "history.forward()")
        soon(a, "$('h1').textContent === 'Black tea'")
        click(a, {"link", "All products"})
        soon(a, "$$('tbody tr').length === 3 && location.search === ''")
        stays([a, b])
      end

      test "a dialog stays open while its row changes", %{url: url} do
        {a, b} = open_two(url)
        click(a, {"button", "Delete Coffee"})
        soon(a, "$('#delete-3').open")
        assert eval(a, "document.activeElement.innerText") == "Keep"
        click(b, {"button", "Add one Coffee"})
        soon(a, stock(3, 6))
        assert eval(a, "$('#delete-3').open")
        click(a, "#delete-3 [command=close]")
        soon(a, "!$('#delete-3').open")
        assert eval(a, "document.activeElement.ariaLabel") == "Delete Coffee"
        delete(a, "Coffee")
        for page <- [a, b], do: soon(page, "$$('tbody tr').length === 2")
        stays([a, b])
      end

      test "a card with a shadow root keeps its state", %{url: url} do
        {a, b} = open_two(url)
        click(a, {"link", "Green tea"})
        soon(a, "$('product-card')?.shadowRoot?.querySelector('slot[name=stock]')")
        assert eval(a, "getComputedStyle($('product-card')).display") == "grid"
        assert eval(a, "getComputedStyle($('product-card h1')).marginTop") == "0px"
        eval(a, "$('product-card').shadowRoot.querySelector('details').open = true")
        fill(a, {"spinbutton", "Quantity"}, "3")
        click(b, {"button", "Add one Green tea"})
        soon(a, "$('#stock').textContent === '6'")
        click(a, {"button", "Add to the stock"})
        soon(a, "$('#stock').textContent === '9'")
        assert eval(a, "$('product-card').shadowRoot.querySelector('details').open")
        assert eval(a, "$('[name=count]').value") == "3"
        stays([a, b])
      end

      test "a place that a script removed gives an error, and the page goes on", %{url: url} do
        {a, b} = open_two(url)
        click(a, {"link", "Green tea"})
        soon(a, "$('#stock')")
        eval(a, "$('#stock').replaceChildren()")
        click(b, {"button", "Add one Green tea"})
        soon(a, "test.errors.length === 1")
        assert [error] = errors(a)
        assert error =~ ~s(The page has no place ")
        click(a, {"link", "All products"})
        soon(a, stock(1, 6))
        stays([a, b])
      end
    end
  end

  describe "the connection" do
    setup do
      start_supervised!({Shop.Products, @names})
      serve(Shop)
    end

    test "the page loads one script", %{url: url} do
      page = open(url <> "/products")

      scripts =
        "performance.getEntriesByType('resource').filter((e) => e.initiatorType === 'script').map((e) => new URL(e.name).pathname)"

      assert eval(page, scripts) == ["/products"]
    end

    test "with no stream, a command loads the page", %{url: url} do
      page = open(url <> "/products/3")
      # The browser cannot open a stream again.
      eval(page, """
      (window.same = 1, window.EventSource = class extends EventTarget {
        static CLOSED = 2;
        readyState = 2;
        constructor() { super(); setTimeout(() => this.dispatchEvent(new Event("error"))); }
        close() {}
      }, 1)
      """)

      for process <- pages(), do: Process.exit(process, :kill)
      click(page, {"button", "One more"})
      soon(page, "window.same === undefined && $('#stock')?.textContent === '6'", 10_000)
    end

    test "a server that starts again", %{url: url, port: port} do
      page = open(url <> "/products")
      eval(page, "(window.same = 1)")
      fill(page, {"searchbox", "Search"}, "tea")
      soon(page, "$$('tbody tr').length === 2")
      fill(page, {"textbox", "New product"}, "half")
      click(page, {"button", "Add one Green tea"})
      soon(page, stock(1, 6))

      stop_server()
      for process <- pages(), do: Process.exit(process, :kill)
      stop_supervised!(Shop.Products)
      start_supervised!({Shop.Products, @names})
      serve(Shop, port: port)

      soon(page, stock(1, 5), 15_000)
      click(page, {"button", "Add one Black tea"})
      soon(page, stock(2, 6))
      assert eval(page, "[$$('tbody tr').length, $('[name=name]').value, same]") == [2, "half", 1]
    end
  end

  defp open_two(url) do
    pages = {a, b} = {open(url <> "/products"), open(url <> "/products")}
    for page <- [a, b], do: eval(page, "(window.same = 1)")
    pages
  end

  # The browser did not load the page again. No error came, and no part of a change stays.
  defp stays(pages) do
    for page <- pages do
      assert eval(page, "window.same") == 1
      assert eval(page, "$$('aria-live > template').length") == 0
      assert errors(page) == []
    end
  end

  defp stock(id, count), do: "$('#product-#{id} td')?.textContent === '#{count}'"

  defp add(page, name) do
    fill(page, {"textbox", "New product"}, name)
    click(page, {"button", "Add"})
  end

  defp delete(page, name) do
    click(page, {"button", "Delete #{name}"})
    click(page, "dialog[open] [name=delete]")
    # The dialog goes away with its row. Until then, it stops a click on the page.
    soon(page, "!$('dialog[open]')")
  end
end
