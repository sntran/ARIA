defmodule ARIA.Browser.LateTest do
  # A page whose values come later. The test gives each value.
  use ARIA.Test.BrowserCase

  alias ARIA.Test.Browser.Pages
  alias ARIA.Test.Network

  import ARIA.Test.Poll

  # The title, the heading, the items, and the footer, one time each.
  @content "[document.title, ...$$('h1, li, footer').map((e) => e.textContent)].join()"

  defp shows(page, title, items),
    do: soon(page, @content <> " === '#{title},#{title},#{items},#{title}'")

  defp give do
    assert_receive {:late, name, items, _reject}, 5000
    {name, items}
  end

  # The script of the page waits for a message. The message `:none` gives no script.
  defp hold do
    script = fn ->
      send(:browser_test, {:script, self()})

      receive do
        answer when answer in [:go, :none] -> answer
      end
    end

    serve(Pages, script: script)
  end

  test "the values come with the events, and the page works before them" do
    %{url: url} = serve(Pages)
    page = open(url <> "/late")
    {name, items} = give()
    # The process ended the HTML.
    soon(page, "document.readyState === 'complete'")
    click(page, {"button", "0"})
    soon(page, "$('button').textContent === '1'")
    fill(page, "#typed", "text")
    shows(page, "…", "They come soon.")

    name.("Tea")
    shows(page, "Tea", "They come soon.")
    items.(["a", "b"])
    shows(page, "Tea", "a,b")
    assert eval(page, "$('#typed').value") == "text"
    assert eval(page, "test.connections") == 1
    assert errors(page) == []
    refute_received {:late, _, _, _}
  end

  test "a value that comes during the load of the script" do
    %{url: url} = hold()
    page = load(url <> "/late")
    {name, items} = give()
    assert_receive {:script, script}, 5000
    shows(page, "…", "They come soon.")
    [process] = pages()
    name.("Tea")
    until(fn -> :sys.get_state(process).state.name == "Tea" end)
    send(script, :go)
    connected(page)
    shows(page, "Tea", "They come soon.")

    items.(["a", "b"])
    shows(page, "Tea", "a,b")
    click(page, {"button", "0"})
    soon(page, "$('button').textContent === '1'")
    assert errors(page) == []
    assert pages() == [process]
    refute_received {:late, _, _, _}
  end

  test "a page with no script gets all the values" do
    %{url: url} = hold()
    page = load(url <> "/late")
    {name, items} = give()
    assert_receive {:script, script}, 5000
    send(script, :none)
    shows(page, "…", "They come soon.")
    items.(["a", "b"])
    soon(page, "$$('aria-live').length === 2")
    # Only the parser of Chrome has `<template for>`.
    if kind() == "chrome", do: shows(page, "…", "a,b")
    assert eval(page, "document.readyState") == "loading"
    name.("Tea")
    soon(page, "document.readyState === 'complete'")
    if kind() == "chrome", do: shows(page, "Tea", "a,b")
    assert eval(page, "document.body.lastElementChild.localName") == "aria-live"
  end

  test "a page that lost a part of its HTML loads again" do
    %{port: port} = hold()
    network = start_supervised!({Network, port})
    page = load("http://127.0.0.1:#{Network.port(network)}/late")
    {name, _items} = give()
    assert_receive {:script, script}, 5000
    shows(page, "…", "They come soon.")
    [process] = pages()

    Network.lose(network, "GET /late HTTP")
    name.("Tea")
    until(fn -> :sys.get_state(process).state.name == "Tea" end)
    send(script, :go)
    until(fn -> not :sys.get_state(process).html end)
    Network.lose(network, nil)

    assert_receive {:late, name, _items, _reject}, 10_000
    # Chrome and Firefox keep the script.
    if kind() == "webkit" do
      assert_receive {:script, script}, 5000
      send(script, :go)
    end

    connected(page)
    name.("Tea")
    shows(page, "Tea", "They come soon.")
  end

  test "a page whose value fails again and again gets a longer delay" do
    %{url: url} = serve(Pages)
    page = load(url <> "/late")

    fail = fn count ->
      assert_receive {:late, _name, _items, reject}, 5000
      connected(page, count)
      if count == 4, do: eval(page, "new Promise((resolve) => setTimeout(resolve, 5_100))")
      reject.(%RuntimeError{message: "no items"})
      # The delay of the script starts after the browser knows that the page went away.
      soon(page, "test.delays.length >= #{count}", 10_000)
    end

    ExUnit.CaptureLog.capture_log(fn -> for count <- 1..4, do: fail.(count) end)
    assert [first, second, third, fourth] = eval(page, "test.delays")
    assert first < 250
    assert second >= 250
    assert third >= 750
    # The page was there for more than 5 seconds.
    assert fourth < 250
  end
end
