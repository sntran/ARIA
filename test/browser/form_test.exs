defmodule ARIA.Browser.FormTest do
  # A form of a page, and the time that it needs on the server.
  use ARIA.Test.BrowserCase

  alias ARIA.Test.Browser.Pages

  setup context do
    serve(Pages, without: context[:without] || [])
  end

  describe "a form with a reset" do
    setup %{url: url} do
      page = open(url <> "/form")
      eval(page, "(window.resets = 0, $('form').addEventListener('reset', () => resets++), 1)")
      %{page: page}
    end

    @fields "[$('#text').value, $('#more').value, $('#kind').value, $('#box').checked]"

    test "each field has its first value after the work", %{page: page} do
      fill(page, "#text", "one")
      fill(page, "#more", "x")
      eval(page, "$('#kind').value = 'a'")
      click(page, "#box")
      click(page, "#reset")
      soon(page, "$('li')?.textContent === 'one/x/a/on' && resets === 1")
      assert eval(page, @fields) == ["", "first", "b", false]
      assert eval(page, "document.activeElement.id") == "reset"
      assert errors(page) == []
    end

    test "an error keeps the text, and the button Reset does its work", %{page: page} do
      fill(page, "#text", "bad")
      fill(page, "#more", "y")
      click(page, "#reset")
      soon(page, "$('#error').textContent === 'This is bad.'")
      assert eval(page, @fields) == ["bad", "y", "b", false]
      click(page, "#native")
      assert eval(page, @fields) == ["", "first", "b", false]
      assert errors(page) == []
    end

    test "the text that the user types during the work stays", %{page: page} do
      fill(page, "#text", "two")
      click(page, "#slow")
      click(page, "#text")
      # The key End.
      type(page, "\uE010 and three")
      soon(page, "$('li')?.textContent === 'two/first/b/'")
      assert eval(page, "$('#text').value") == " and three"

      fill(page, "#text", "four")
      click(page, "#slow")
      fill(page, "#text", "new")
      soon(page, "$$('li').length === 2")
      assert eval(page, "$('#text').value") == "new"
      assert errors(page) == []
    end

    test "each <output> keeps its place and its form", %{page: page} do
      outputs =
        "[$('#error').textContent, $('#far').textContent, $('#error').form?.id, $('#far').form?.id, $('#error').hasAttribute('form')]"

      for count <- 1..2 do
        fill(page, "#text", "#{count}")
        click(page, "#reset")
        soon(page, "$$('li').length === #{count} && resets === #{count}")
        fill(page, "#text", "bad")
        click(page, "#reset")
        soon(page, "$('#error').textContent === 'This is bad.'")
        assert eval(page, outputs) == ["This is bad.", "#{count}", "form", "form", false]
      end

      assert errors(page) == []
    end
  end

  describe "the requests of a page" do
    setup %{url: url} do
      page = open(url <> "/wait")

      # A log of the requests. The next one fails when `window.fail` is true.
      eval(page, """
      (window.same = 1, window.log = [], window.fetch = new Proxy(fetch, {
        async apply(fetch, self, options) {
          log.push("start");
          if (window.fail) { window.fail = false; throw new TypeError("no network"); }
          try { return await Reflect.apply(fetch, self, options); } finally { log.push("end"); }
        }
      }), 1)
      """)

      %{page: page}
    end

    test "two fast clicks are two requests, in sequence", %{page: page} do
      eval(page, "($('#fast').click(), $('#fast').click())")
      soon(page, "$('h1').textContent === '2' && log.length === 4")
      assert eval(page, "log.join(' ')") == "start end start end"
      assert errors(page) == []
    end

    test "a request that fails gives an error, and the next one goes", %{page: page} do
      eval(page, "(window.fail = true, $('#fast').click(), $('#fast').click())")
      soon(page, "$('h1').textContent === '1' && log.length === 3")
      assert [error] = errors(page)
      assert error =~ "no network"
    end

    @tag without: ["window.navigation"]
    test "a slow form with no Navigation API", %{page: page} do
      click(page, "#slow")
      soon(page, "$('h1').textContent === '1'")
      assert eval(page, "[window.same, typeof navigation]") == [1, "undefined"]
      assert errors(page) == []
    end
  end

  # The sign of the browser is a navigation that keeps the page.
  describe "the sign of a slow request" do
    setup %{url: url} do
      page = open(url <> "/wait")
      watch(page)
      %{page: page}
    end

    # The button Back can show the same page, which has the listeners.
    defp watch(page) do
      eval(page, """
      window.log || (window.same = 1, window.log = [],
       navigation.addEventListener("navigate", ({ navigationType }) => log.push([navigationType, performance.now()])),
       navigation.addEventListener("navigatesuccess", () => log.push(["success", performance.now()])),
       navigation.addEventListener("navigateerror", () => log.push(["error", performance.now()])), 1)
      """)
    end

    # Clicks in one task, and waits for the last answer. The result has the navigations, with
    # the time after the click.
    defp signs(page, ids, count) do
      clicks = Enum.map_join(ids, ", ", &"$('##{&1}').click()")
      start = eval(page, "(log.length = 0, window.start = performance.now(), #{clicks}, start)")
      soon(page, "$('h1').textContent === '#{count}' && !navigation.transition")
      for [type, time] <- eval(page, "log"), do: {type, time - start}
    end

    test "a fast request has none", %{page: page} do
      assert signs(page, ["fast"], 1) == []
      assert signs(page, List.duplicate("fast", 10), 11) == []
    end

    test "it comes after 1 second, and ends with the answer", %{page: page} do
      fill(page, "#typed", "typed")
      eval(page, "(navigation.updateCurrentEntry({ state: 7 }), scrollTo(0, 20), 1)")

      facts =
        "[navigation.currentEntry.key, navigation.currentEntry.getState(), history.length, scrollY, $('#typed').value, document.activeElement.id, location.href]"

      before = eval(page, facts)
      assert [{"reload", first}, {"success", last}] = signs(page, ["slow"], 1)
      assert first >= 990 and last >= 1790
      assert eval(page, facts) == before

      assert [{"reload", first}, {"success", last}] = signs(page, ["command"], 2)
      assert first >= 990 and last >= 1490
      assert eval(page, "window.same") == 1
      assert errors(page) == []
    end

    test "requests that follow have one", %{page: page} do
      assert [{"reload", first}, {"success", last}] = signs(page, ["slow", "other"], 2)
      assert first >= 990 and last >= 2990

      eval(page, "log.length = 0")
      click(page, "#slow")
      soon(page, "navigation.transition")
      click(page, "#other")
      soon(page, "$('h1').textContent === '4' && !navigation.transition")
      assert [["reload", _], ["success", _]] = eval(page, "log")
    end

    test "a link, a download, and a fault end it", %{page: page} do
      signs = signs(page, ["file", "slow"], 1)
      assert List.keymember?(signs, "reload", 0)
      assert {"success", _time} = List.last(signs)

      click(page, "#slow")
      soon(page, "navigation.transition")
      click(page, "#link")

      soon(
        page,
        "$('h1').textContent === '0' && location.search === '?link=1' && !navigation.transition"
      )

      types = eval(page, "log.map(([type]) => type)")
      assert "error" in types and List.last(types) == "success"
      assert errors(page) == []

      ExUnit.CaptureLog.capture_log(fn ->
        click(page, "#fault")
        soon(page, "navigation.transition")
        soon(page, "!navigation.transition")
        connected(page, 2)
      end)

      assert [error] = errors(page)
      assert error =~ "500"
      click(page, "#fast")
      soon(page, "$('h1').textContent === '1'")
      assert eval(page, "window.same") == 1
    end

    test "a page with no process goes on, and comes back", %{page: page} do
      click(page, "#slow")
      click(page, "#away")
      soon(page, "document.title === 'none'")
      eval(page, "(setTimeout(() => history.back()), 1)")
      soon(page, "document.title === 'Wait'")
      connected(page)
      watch(page)
      count = eval(page, "+$('h1').textContent")
      assert [{"reload", _}, {"success", _}] = signs(page, ["other"], count + 1)
    end
  end
end
