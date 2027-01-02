defmodule ARIA.LateTest do
  # A promise in the state of a page becomes its value.
  use ExUnit.Case, async: true

  import ARIA.Test.Poll
  import ExUnit.CaptureLog

  alias ARIA.Live.Page
  alias ARIA.Test.Late
  alias ARIA.Test.Patch
  alias Web.Promise
  alias Web.ReadableStream
  alias Web.ReadableStreamDefaultReader
  alias Web.TextDecoder

  # A request with no server. `init` gives the state.
  defp request(init, method \\ :get, query \\ "", fields \\ nil, headers \\ []) do
    conn = Plug.Test.conn(method, "/late" <> query, fields)
    conn = Enum.reduce(headers, conn, fn {name, value}, conn -> put(conn, name, value) end)
    Late.call(Plug.Conn.assign(conn, :init, init), [])
  end

  defp put(conn, name, value), do: Plug.Conn.put_req_header(conn, name, value)

  # The first HTML of a page with promises. `state` is a function of them.
  defp open(count \\ 1, state \\ fn [promise] -> %{one: promise} end) do
    init = Late.init(count, self(), state)
    request = Web.Request.new("http://localhost/late")

    context = %{
      request: request,
      url: Web.URL.new(request.url),
      params: %{},
      assigns: %{init: init}
    }

    {:html, html, stream} = Page.html(Late, context, nil)
    body = Page.html_stream(stream, html, false)
    reader = ReadableStream.get_reader(body)
    assert_received {:resolve, resolve}
    {reader, read(reader), elem(stream, 0), resolve}
  end

  defp read(reader), do: Web.await(ReadableStreamDefaultReader.read(reader)).value

  defp items(html),
    do: for([_, item] <- Regex.scan(~r/<li[^>]*>(.*?)<\/li>/, text(html)), do: item)

  defp text(html), do: Regex.replace(~r/<\?.*?>/, html, "")

  test "each value comes at the end of the HTML, and then the HTML ends" do
    {reader, first, page, [give_one, give_two]} =
      open(2, fn [one, two] -> %{name: "Tea", one: one, two: two} end)

    assert items(first) == ["Tea", "wait", "wait"]
    assert first =~ ~r{</footer><script src="\?aria-script=\w+"></script>$}

    give_two.("2")
    second = read(reader)
    html = Patch.apply(first, second)
    assert items(html) == ["Tea", "wait", "2"]
    assert [_id] = Regex.run(~r{<aria-live page="[\w-]+/[\d.]+"></aria-live>$}, second)

    give_one.("<1>")
    html = Patch.apply(html, read(reader))
    assert items(html) == ["Tea", "&#60;1&#62;", "2"]
    assert read(reader) == "</body>"
    assert read(reader) == nil

    # The process waits for the script.
    assert %{stream: nil, waiting: true, promises: []} = :sys.get_state(page)
  end

  test "the server sends the first part before the values" do
    init = Late.init(1, self(), fn [promise] -> %{one: promise} end)
    plug = fn conn, _options -> Late.call(Plug.Conn.assign(conn, :init, init), []) end

    options = [plug: plug, ip: :loopback, port: 0, startup_log: false]
    options = options ++ [thousand_island_options: [shutdown_timeout: 100]]
    server = start_supervised!({Bandit, options})
    {:ok, {_address, port}} = ThousandIsland.listener_info(server)

    for {encoding, name} <- [{"identity", nil}, {"zstd", "zstd"}] do
      headers = %{"accept-encoding" => encoding}
      response = Web.await(Web.fetch("http://127.0.0.1:#{port}/late", headers: headers))
      assert Web.Headers.get(response.headers, "content-encoding") == name
      assert Web.Headers.get(response.headers, "content-type") == "text/html; charset=utf-8"
      reader = ReadableStream.get_reader(response.body)
      html = TextDecoder.decode(TextDecoder.new(), read(reader))
      assert items(html) == ["wait"]
      Web.await(ReadableStreamDefaultReader.cancel(reader))
    end
  end

  test "a page with no later values is not a stream" do
    conn = request(fn -> %{one: 1} end)
    assert conn.resp_body =~ ~r{</aria-live><script defer src="\?aria-script=\w+"></script>}
    assert conn.state == :sent
  end

  test "the state can be a promise" do
    {reader, first, _page, [resolve]} = open(1, fn [promise] -> promise end)
    assert items(first) == ["wait"]
    resolve.(5)
    assert items(Patch.apply(first, read(reader))) == ["5"]
  end

  test "the stream of events takes the place of the HTML" do
    {reader, first, page, [resolve]} = open()
    [_, id] = Regex.run(~r/<aria-live page="(.*?)">/, first)
    pull = ReadableStreamDefaultReader.read(reader)
    until(fn -> :sys.get_state(page).pull end)

    events = Page.open(Late, %{}, id, nil, false)
    assert Web.await(pull).value == "</body>"
    events = ReadableStream.get_reader(events.body)
    assert read(events) =~ ~r{^retry: \d+\nid: [\w-]+/[\d.]+\nevent: page\ndata: [\d.]+\n\n}
    resolve.(1)
    assert read(events) =~ "<?end></li>"
  end

  test "a stream that connects after a later value has the version of all the HTML" do
    {reader, first, _page, [give, _]} = open(2, fn [one, two] -> %{one: one, two: two} end)
    give.(1)
    second = read(reader)
    [[_, old], [_, new]] = Regex.scan(~r/<aria-live page="(.*?)">/, first <> second)
    events = ReadableStream.get_reader(Page.open(Late, %{}, old, nil, false).body)
    [_, id] = Regex.run(~r/^id: (.*)$/m, read(events))
    assert List.last(String.split(id, "/")) == List.last(String.split(new, "/"))
  end

  test "the HTML does not wait for a value with no end" do
    {reader, _first, page, _resolve} = open()
    send(page, {:timeout, :sys.get_state(page).timer, :page})
    assert read(reader) == "</body>"
    assert %{stream: nil, promises: [%Promise{}]} = :sys.get_state(page)
  end

  test "a page that waits for no browser gives all the values in one part" do
    processes =
      for _page <- 1..1000 do
        spawn_link(fn ->
          :pg.join(Page, :waiting, self())
          Process.sleep(:infinity)
        end)
      end

    until(fn -> length(:pg.get_local_members(Page, :waiting)) >= 1000 end)
    later = &Promise.then(Promise.resolve(&1), fn value -> value end)
    conn = request(fn -> %{one: later.(1), two: later.(2)} end)
    assert items(conn.resp_body) == ["1", "2"]
    for process <- processes, do: Process.exit(process, :normal)
    for process <- processes, do: Process.unlink(process)
    for process <- processes, do: Process.exit(process, :kill)
    until(fn -> length(:pg.get_local_members(Page, :waiting)) < 1000 end)
  end

  test "a request for the header fields does not wait" do
    init = Late.init(1, self(), fn [promise] -> %{one: promise} end)
    assert request(init, :head).status == 200
  end

  test "a form with no script gives a redirect when only its promises are different" do
    init = fn -> %{one: Promise.then(Promise.resolve(1), & &1), set: "x"} end
    conn = request(init, :post, "", %{"set" => "x"})
    assert conn.status == 303

    conn = request(init, :post, "", %{"set" => "y"})
    assert {conn.status, conn.state} == {200, :chunked}
    assert items(conn.resp_body) |> Enum.sort() == ["1", "wait", "y"]
  end

  test "a form can give a promise, and a later form takes its place" do
    {reader, first, _page, _resolve} = open()
    [_, id] = Regex.run(~r/<aria-live page="(.*?)">/, first)
    events = ReadableStream.get_reader(Page.open(Late, %{}, id, nil, false).body)
    assert read(reader) == "</body>"
    [_, id] = Regex.run(~r/^id: (.*)$/m, read(events))
    name = List.first(String.split(id, "/"))

    {old, _resolve, reject} = Promise.with_resolvers()
    [process] = :pg.get_members(Page, name)
    :sys.replace_state(process, &%{&1 | state: %{one: old}, promises: [old]})
    assert Page.submit(name, %{"later" => "tea"}) == 204
    until(fn -> :sys.get_state(process).state.set == "TEA" end)

    :sys.replace_state(process, &%{&1 | state: %{one: 1}, promises: []})
    # Its rejection is not a fault of the page.
    reject.("old")
    GenServer.cast(process, {:ended, old, {:rejected, "old"}})
    assert :sys.get_state(process).state == %{one: 1}
  end

  test "a rejection with no catch is a fault of the page, with the place of the fault" do
    log =
      capture_log(fn ->
        {reader, _first, page, [resolve]} =
          open(1, fn [promise] -> %{one: Promise.then(promise, &String.to_integer/1)} end)

        resolve.("x")
        monitor = Process.monitor(page)
        assert_receive {:DOWN, ^monitor, :process, _page, _reason}
        assert read(reader) == "</body>"
      end)

    assert log =~ "not a textual representation of an integer"
    assert log =~ "binary_to_integer"
  end

  test "the page shows the value of catch" do
    fault = fn 1 -> raise "a fault" end
    other = fn %RuntimeError{} -> "no value" end

    {reader, first, _page, [resolve]} =
      open(1, fn [promise] -> %{one: promise |> Promise.then(fault) |> Promise.catch(other)} end)

    resolve.(1)
    assert items(Patch.apply(first, read(reader))) == ["no value"]
  end

  test "a document with no end tag of the body" do
    opened = {self(), make_ref()}
    reader = ReadableStream.get_reader(Page.html_stream(opened, "<p>", false))
    assert read(reader) =~ ~r/^<p><script /
  end
end
