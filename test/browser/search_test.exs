defmodule ARIA.Browser.SearchTest do
  # A live search. Each request needs 100 ms on the server, and tells the test its text.
  use ARIA.Test.BrowserCase

  alias ARIA.Test.Browser.Pages

  setup context do
    %{url: url} = serve(Pages, without: context[:without] || [])
    page = open(url <> "/search")
    assert_receive {:init, ""}
    click(page, "#q")

    eval(page, """
    (window.same = 1, window.log = [], history.replaceState({ mine: 1 }, ""),
     window.navigation?.addEventListener("navigate", (event) =>
       event.destination.sameDocument || log.push(event.navigationType)), 1)
    """)

    %{page: page}
  end

  # The texts that came to the server.
  defp inits(texts \\ []) do
    receive do
      {:init, text} -> inits([text | texts])
    after
      0 -> Enum.reverse(texts)
    end
  end

  defp shows(page, text, time \\ 5000),
    do: soon(page, "$('h1').textContent === #{JSON.encode!(text)}", time)

  # Puts a text in the field in one task, one key after the other.
  defp keys(text) do
    """
    ($('#q').focus(), $('#q').value = "", [...#{JSON.encode!(text)}].forEach((key) => {
      $('#q').value += key;
      $('#q').dispatchEvent(new InputEvent("input", { bubbles: true }));
    }))
    """
  end

  for {title, without} <- [
        {"with the Navigation API", []},
        {"with no Navigation API", ["window.navigation"]}
      ] do
    describe title do
      @describetag without: without

      test "each key changes the URL, and is not a navigation", %{page: page} do
        for key <- String.graphemes("greentea!!") do
          type(page, key)
          eval(page, "new Promise((resolve) => setTimeout(resolve, 30))")
        end

        shows(page, "greentea!!")

        state =
          "[$('#q').value, document.activeElement.id, location.search, history.state.mine, log, same]"

        assert eval(page, state) == ["greentea!!", "q", "?q=greentea%21%21", 1, [], 1]

        # While a request is on its way, only the last key waits.
        inits = inits()
        assert List.last(inits) == "greentea!!" and length(inits) < 10
        assert errors(page) == []
      end

      test "keys in one task are at most two requests", %{page: page} do
        eval(page, keys("abcdef"))
        shows(page, "abcdef")
        assert length(inits()) <= 2
        assert eval(page, "$('#q').value") == "abcdef"
        assert errors(page) == []
      end

      test "a field with no form, a fragment, and `history` make no request", %{page: page} do
        click(page, "#alone")
        type(page, "x")
        click(page, "#hash")
        eval(page, "history.pushState({}, '', '?q=script')")
        # The last request shows that no other one came before it.
        eval(page, keys("end"))
        shows(page, "end")
        assert Enum.all?(inits(), &(&1 in ["e", "en", "end"]))
        assert errors(page) == []
      end
    end
  end

  test "a slow search has the sign of the browser", %{page: page} do
    eval(page, keys("slow"))
    soon(page, "navigation.transition")
    shows(page, "slow")
    soon(page, "!navigation.transition")
    assert eval(page, "log") == ["reload"]
    assert errors(page) == []
  end

  test "a link during the typing takes its place, and Back shows the search", %{page: page} do
    eval(page, "(#{keys("two")}, $('#link').click())")
    shows(page, "link")
    soon(page, "$('#q').value === 'link' && location.search === '?q=link'")
    # The key waits for the link only in Chrome: the other browsers tell about a link later.
    if kind() == "chrome", do: assert(inits() == ["link"])
    eval(page, "history.back()")
    shows(page, "two")
    soon(page, "$('#q').value === 'two' && location.search === '?q=two'")
    assert eval(page, "same") == 1
    assert errors(page) == []
  end

  test "a key during a link takes its place", %{page: page} do
    eval(page, "($('#link').click(), new Promise((resolve) => setTimeout(resolve, 30)))")
    eval(page, keys("key"))
    shows(page, "key")
    assert eval(page, "[$('#q').value, location.search, same]") == ["key", "?q=key", 1]
    assert errors(page) == []
  end
end
