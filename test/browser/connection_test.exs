defmodule ARIA.Browser.ConnectionTest do
  # A network that goes away and comes back, and the end of a page.
  use ARIA.Test.BrowserCase

  import ARIA.Test.Poll

  alias ARIA.Test.Browser.Pages
  alias ARIA.Test.Network
  alias Web.BroadcastChannel

  setup do
    %{port: port} = serve(Pages)
    network = start_supervised!({Network, port})
    page = open("http://127.0.0.1:#{Network.port(network)}/count/a")
    eval(page, "(window.same = 1)")
    assert_received {:init, "a"}
    [process] = pages()
    %{page: page, network: network, process: process}
  end

  # A different user changes the page.
  defp add do
    channel = BroadcastChannel.new("count")
    BroadcastChannel.post_message(channel, :add)
    BroadcastChannel.close(channel)
  end

  defp shows(page, text, time \\ 5000) do
    soon(page, "document.title === '#{text}' && $('h1')?.textContent === '#{text}'", time)
  end

  # The page has the same process, and no more calls of `init/1`.
  defp same(page, process) do
    assert pages() == [process]
    refute_received {:init, _name}
    assert eval(page, "window.same") == 1
    assert errors(page) == []
  end

  test "after a cut, the page has the changes of that time", context do
    %{page: page, network: network, process: process} = context
    fill(page, "[name=free]", "typed")
    eval(page, "$('[name=add]').click()")
    shows(page, "a 1")

    Network.down(network)
    lost(page)
    add()
    Network.up(network)
    shows(page, "a 11", 15_000)
    assert eval(page, "$('[name=free]').value") == "typed"
    click(page, {"button", "Add"})
    shows(page, "a 12")
    same(page, process)
  end

  test "a change that the network lost comes again", context do
    %{page: page, network: network, process: process} = context
    Network.lose(network, true)
    add()
    # The process sent the change, and waits for the next one.
    until(fn -> :sys.get_state(process).pull != nil end)
    Network.cut(network)
    Network.lose(network, false)
    shows(page, "a 10", 15_000)
    same(page, process)
  end

  test "the clicks with no connection go after it", context do
    %{page: page, network: network, process: process} = context
    Network.down(network)
    lost(page)
    for _click <- 1..2, do: click(page, {"button", "Add"})
    Network.up(network)
    shows(page, "a 2", 15_000)
    same(page, process)
  end

  test "a link with no connection goes after it, and then the same page comes back", context do
    %{page: page, network: network, process: process} = context
    Network.down(network)
    lost(page)
    click(page, {"link", "b"})
    Network.up(network)
    shows(page, "b 0", 15_000)
    assert_received {:init, "b"}

    Network.down(network)
    lost(page)
    add()
    Network.up(network)
    shows(page, "b 10", 15_000)
    same(page, process)
  end

  test "a process that stops: a new one gets the current URL", context do
    %{page: page, process: process} = context
    click(page, {"link", "c"})
    shows(page, "c 0")
    assert_received {:init, "c"}
    click(page, {"button", "Add"})
    shows(page, "c 1")
    Process.exit(process, :kill)
    shows(page, "c 0", 15_000)
    assert_received {:init, "c"}
    [new] = pages()
    click(page, {"button", "Add"})
    shows(page, "c 1")
    same(page, new)
  end

  test "a page that the user closes, Back, and a reload", context do
    %{page: page, process: process} = context
    monitor = Process.monitor(process)
    eval(page, "(setTimeout(() => location.href = '/none'), 1)")
    # The process does not wait 15 seconds for the browser.
    assert_receive {:DOWN, ^monitor, :process, _process, :normal}
    soon(page, "document.title === 'none'")

    eval(page, "(setTimeout(() => history.back()), 1)")
    soon(page, "$('h1')?.textContent === 'a 0'")
    connected(page)
    [process] = pages()
    click(page, {"button", "Add"})
    shows(page, "a 1")

    monitor = Process.monitor(process)
    eval(page, "(setTimeout(() => location.reload()), 1)")
    assert_receive {:DOWN, ^monitor, :process, _process, :normal}
    connected(page)
    assert [_process] = pages()
  end
end
