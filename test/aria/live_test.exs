defmodule ARIA.Test.ParsedRouter do
  @moduledoc false
  # A router after `Plug.Parsers`, as in Phoenix.
  use Plug.Router

  plug(Plug.Parsers, parsers: [:urlencoded, :multipart])
  plug(:match)
  plug(:dispatch)

  match("/echo/:id", to: ARIA.Test.Echo)
end

defmodule ARIA.Test.Router do
  @moduledoc false
  use Plug.Router

  plug(:user)
  plug(:match)
  plug(:dispatch)

  match("/echo/:id", to: ARIA.Test.Echo)
  match("/text", to: ARIA.Test.Text)
  forward("/parsed", to: ARIA.Test.ParsedRouter)
  match(_, to: Shop)

  defp user(conn, _options), do: assign(conn, :user, "Ann")
end

defmodule ARIA.LiveTest do
  # A true server, with the routes of the example and of the test pages. The example has a
  # name for its process: the tests run one after the other.
  use ExUnit.Case, async: false

  import ARIA.Test.Poll
  import ExUnit.CaptureLog

  alias ARIA.Live
  alias ARIA.Live.Page
  alias ARIA.Test.Echo
  alias ARIA.Test.Rows
  alias ARIA.Test.Text
  alias ARIA.Test.Visit
  alias Web.AbortController
  alias Web.BroadcastChannel
  alias Web.FormData
  alias Web.Headers
  alias Web.ReadableStream
  alias Web.ReadableStreamDefaultReader
  alias Web.Response
  alias Web.TextDecoderStream
  alias Web.URLSearchParams

  setup do
    start_supervised!({Shop.Products, ["Green tea", "Black tea", "Coffee"]})
    options = [plug: ARIA.Test.Router, ip: :loopback, port: 0, startup_log: false]
    options = options ++ [thousand_island_options: [shutdown_timeout: 100]]
    server = start_supervised!({Bandit, options})
    {:ok, {_address, port}} = ThousandIsland.listener_info(server)
    %{url: "http://127.0.0.1:#{port}"}
  end

  defp request(url, init \\ []) do
    response = Web.await(Web.fetch(url, [redirect: "manual"] ++ init))
    {response.status, Web.await(Response.text(response)), response.headers}
  end

  defp post(url, body, headers \\ %{}) do
    body = if is_map(body) and not is_struct(body), do: URLSearchParams.new(body), else: body
    {status, text, _headers} = request(url, method: "POST", body: body, headers: headers)
    {status, text}
  end

  # Opens the stream of a page. Its events come to the test as `{tag, type, data}`, and
  # its end as `{tag, "end"}`. An `EventSource` can lose the events that come before its
  # listeners.
  defp open(url, tag, id \\ nil) do
    {200, html, _headers} = request(url)
    test = self()
    mark = if url =~ "?", do: "&", else: "?"
    url = "#{url}#{mark}aria-page=#{id || id(html)}"
    abort = AbortController.new()
    init = [headers: %{"accept" => "text/event-stream"}, signal: abort.signal]

    start_supervised!(
      {Task,
       fn ->
         response = Web.await(Web.fetch(url, init))
         "text/event-stream" = Headers.get(response.headers, "content-type")
         text = ReadableStream.pipe_through(response.body, TextDecoderStream.new())
         read(ReadableStream.get_reader(text), "", &send(test, {tag, &1, &2}))
         send(test, {tag, "end"})
       end},
      id: make_ref()
    )

    %{abort: abort, headers: headers(tag)}
  end

  # The name and the version of the page in the HTML.
  defp id(html) do
    [_, id] = Regex.run(~r{<aria-live page="([\w-]*/[\d.]+)">}, html)
    id
  end

  defp name(id), do: id |> String.split("/") |> List.first()
  defp version(id), do: id |> String.split("/") |> List.last()

  defp read(reader, rest, tell) do
    case Web.await(ReadableStreamDefaultReader.read(reader)) do
      %{done: true} ->
        :ok

      %{value: text} ->
        {events, [rest]} = Enum.split(String.split(rest <> text, "\n\n"), -1)
        for event <- events, do: event(String.split(event, "\n"), tell)
        read(reader, rest, tell)
    end
  catch
    # The test closed the connection.
    :exit, _abort -> :ok
  end

  defp event([": ping"], _tell), do: :ok

  # The data of a change, or of a URL. For the first event, the identifier.
  defp event(lines, tell) do
    fields =
      lines |> Enum.map(&String.split(&1, ": ", parts: 2)) |> Enum.group_by(&hd/1, &List.last/1)

    [type] = Map.get(fields, "event", ["change"])
    tell.(type, Enum.join(fields[if(type == "page", do: "id", else: "data")], "\n"))
  end

  defp headers(tag) do
    assert_receive {^tag, "page", id}
    %{"aria-live" => name(id)}
  end

  defp next(tag) do
    assert_receive {^tag, type, data}
    {type, data}
  end

  defp change(name, html),
    do: ~s(<template for="#{name}"><?start name="#{name}">#{html}<?end></template>)

  defp text(html), do: html |> String.replace("&#34;", ~s(")) |> String.replace("&#62;", ">")

  defp shows?(html, name, value), do: html =~ ~s(<?start name="#{name}">#{value}<?end>)

  test "a click changes each open page", %{url: url} do
    list = open(url <> "/products", :list)
    _product = open(url <> "/products/1", :product)
    assert_receive {:list, "url", "/products"}
    assert_receive {:product, "url", "/products/1"}
    refute_received {_tag, "change", _html}

    assert {204, ""} = post(url <> "/products", %{"more" => "1"}, list.headers)
    stock = change("2.product-1.3", 6)
    assert_receive {:list, "change", ^stock}

    # The document of a product has the number too.
    assert_receive {:product, "change", html}
    assert html =~ "<title>Green tea (6)</title>" and html =~ ~s("value": 6})
    assert String.ends_with?(html, "</script>\n<?end></template>" <> change("1.2", 6))
  end

  test "the error of a form is only in its page, and goes away", %{url: url} do
    url = url <> "/products"
    page = open(url, :a)
    _other = open(url, :b)
    assert {204, ""} = post(url, %{"action" => "add", "name" => ""}, page.headers)
    error = change("3", "Write a name.")
    assert_receive {:a, "change", ^error}
    # The browser resets the form.
    assert {205, ""} = post(url, %{"action" => "add", "name" => "<b>\r\n1\r2\n3"}, page.headers)
    assert_receive {:a, "change", html}
    assert html =~ change("3", "") and html =~ "&#60;b&#62;\n1\n2\n3<?end>?"
    assert_receive {:b, "change", html}
    assert html =~ "&#60;b&#62;" and not (html =~ ~s(for="3"))
  end

  test "a link shows a different page in the same stream", %{url: url} do
    page = open(url <> "/products", :a)
    show = fn path -> request(url <> path, headers: page.headers) |> elem(0) end
    assert {"url", "/products"} = next(:a)
    assert show.("/products?q=TEA%20") == 204
    assert_receive {:a, "change", rows}
    assert rows =~ "Green tea" == false
    assert_receive {:a, "url", "/products?q=TEA%20"}

    # The URL is the last event: the browser then shows its page.
    assert show.("/products/2") == 204
    assert {"change", html} = next(:a)
    assert ~s(<template for="document.1"><?start name="document.1">) <> html = html

    assert html =~
             ~r/^<title>Black tea.*<template for="page">.*<h1 slot="title"><\?start name="1.1">Black tea/s

    assert {"url", "/products/2"} = next(:a)

    # The form goes to the new page.
    assert {204, ""} = post(url <> "/products/2", %{"less" => "2"}, page.headers)
    assert_receive {:a, "change", html}
    assert String.ends_with?(html, change("1.2", 3))

    # A change has the document only when it is different.
    assert show.("/products") == 204
    assert_receive {:a, "change", ~s(<template for="document.1">) <> _html}
    assert show.("/products?q=tea") == 204
    assert_receive {:a, "change", html}
    refute html =~ "document"

    # A page with a different document, and a URL that is no page.
    assert show.("/echo/1") == 205
    assert show.("/none") == 404
    assert {410, "", _headers} = request(url <> "/products", headers: %{"aria-live" => "none"})
  end

  test "an old page gets each place, and a page of an old application is new", %{url: url} do
    {200, html, headers} = request(url <> "/products")
    assert Headers.get(headers, "vary") =~ "accept, aria-live"
    [page, _hash, document, _all] = html |> id() |> version() |> String.split(".")

    # The name of a page that lost its stream, and a page of a server that stopped.
    %{headers: %{"aria-live" => name}} = open(url <> "/products", :a, id(html))

    for name <- [name, "none"] do
      open(url <> "/products", name, "#{name}/#{page}.1.#{document}.1")
      assert_receive {^name, "change", ~s(<template for="document.1">) <> places}
      assert places =~ ~s(<template for="2">) and places =~ change("3", "")
    end

    open(url <> "/products?q=tea", :b, "/1.1.1.1")
    assert_receive {:b, "change", ~s(<template for="page">) <> _page}
    assert_receive {:b, "url", "/products?q=tea"}
  end

  test "with no script, a form gives the page", %{url: url} do
    url = url <> "/products"
    assert {303, ""} = post(url, %{"more" => "1"})
    assert {200, html, _headers} = request(url)
    assert shows?(html, "2.product-1.3", 6)
    assert {200, html} = post(url, %{"action" => "add", "name" => ""})
    assert shows?(html, "3", "Write a name.")
    assert {200, "", _headers} = request(url, method: "HEAD")
  end

  test "the location after a form is relative" do
    for {url, location} <- [
          {"/products?q=tea", "./products?q=tea"},
          {"/", "./"},
          {"//example.com", "./example.com"},
          {"/a/b:c", "./b:c"}
        ] do
      body = URLSearchParams.new(%{"same" => "1"})
      request = Web.Request.new("http://localhost" <> url, method: "POST", body: body)
      response = Live.fetch(Echo, request)
      assert {response.status, Headers.get(response.headers, "location")} == {303, location}
    end
  end

  test "a page of a different site cannot send a form", %{url: url} do
    status = fn headers -> post(url <> "/products", %{"more" => "1"}, headers) |> elem(0) end

    for site <- ["cross-site", "same-site"],
        do: assert(status.(%{"sec-fetch-site" => site}) == 403)

    for site <- ["same-origin", "none"], do: assert(status.(%{"sec-fetch-site" => site}) == 303)

    # A browser with no `Sec-Fetch-Site`.
    for origin <- ["http://example.com", "null"],
        do: assert(status.(%{"origin" => origin}) == 403)

    assert status.(%{"origin" => url}) == 303
    page = %{"aria-live" => "none", "origin" => "http://example.com"}
    assert status.(page) == 403

    assert {405, "", _headers} = request(url <> "/products", method: "DELETE")
    assert {405, ""} = post(url <> "/text", %{"more" => "1"})
  end

  test "the callbacks get the route, the assigns, and the fields", %{url: url} do
    url = url <> "/echo/7?a=1"
    form = FormData.new()
    form = FormData.append(form, "tags", "one")
    form = FormData.append(form, "tags", "two")
    form = FormData.append(form, "name", "é")
    assert {200, html} = post(url, form)
    html = text(html)
    assert html =~ ~s(params: %{"id" => "7"}) and html =~ ~s(user: "Ann")
    assert html =~ ~s(%{"name" => "é", "tags" => ["one", "two"]})
    assert html =~ "/echo/7?a=1"

    file = Web.File.new(["text"], "a.txt")
    form = FormData.new()
    form = FormData.append(form, "file", file)
    assert {200, html} = post(url, form)
    assert text(html) =~ ~s({"a.txt", "text"})
    assert {303, ""} = post(url, %{"same" => "1"})
  end

  test "the parsers of Plug can take the form first", %{url: url} do
    assert {200, html} = post(url <> "/parsed/echo/7", %{"a" => "1"})
    assert text(html) =~ ~s(log: [%{"a" => "1"}])
    assert text(html) =~ ~s("id" => "7")
  end

  test "a page gets the messages of its channels, and not of a channel that it left", %{url: url} do
    page = open(url <> "/echo/one", :a)
    assert_receive {:a, "url", "/echo/one"}
    [one, two, other] = for name <- ["one", "two", "other"], do: BroadcastChannel.new(name)
    BroadcastChannel.post_message(one, 1)
    assert_receive {:a, "change", html}
    assert html =~ "log: [message: 1]"

    # A link to a page with a different channel.
    assert {204, "", _headers} = request(url <> "/echo/two", headers: page.headers)
    assert_receive {:a, "url", "/echo/two"}
    assert_receive {:a, "change", _html}
    [process] = :pg.get_members(Page, page.headers["aria-live"])
    :erlang.trace(process, true, [:receive])
    BroadcastChannel.post_message(one, 2)
    BroadcastChannel.post_message(two, 3)
    assert_receive {:a, "change", html}
    assert html =~ "log: [message: 3]"

    # A form that changes the channels.
    assert {204, ""} = post(url <> "/echo/two", %{"leave" => "1"}, page.headers)
    assert_receive {:a, "change", _html}
    BroadcastChannel.post_message(two, 4)
    BroadcastChannel.post_message(other, 5)
    assert_receive {:a, "change", html}
    assert html =~ "log: [message: 3, message: 5]"

    # The page closed its channels: their messages did not come to the process.
    for {channel, data} <- [{"two", 3}, {"other", 5}],
        do: assert_received({:trace, _, :receive, {_, {:message, ^channel, _, ^data}}})

    for data <- [2, 4],
        do: refute_received({:trace, _, :receive, {_, {:message, _, _, ^data}}})
  end

  test "a message that was on its way from a channel that the page left does nothing", %{url: url} do
    page = open(url <> "/echo/one", :a)
    [process] = :pg.get_members(Page, page.headers["aria-live"])
    before = :sys.get_state(process)
    GenServer.cast(process, {:message, "one", make_ref(), :old})
    GenServer.cast(process, {:message, "none", make_ref(), :old})
    assert :sys.get_state(process) == before
  end

  # The next tests use the handler with no server: `Visit` tells each call of `init/1`.
  defp visit(params \\ %{}, init \\ [], query \\ ""),
    do:
      Live.fetch(
        Visit,
        Web.Request.new("http://localhost/" <> query, init),
        Map.put(params, "test", self())
      )

  # The first HTML: its process, and its identifier.
  defp load(params \\ %{}) do
    html = Web.await(Response.text(visit(params)))
    assert_received {:init, page}
    {page, id(html), html}
  end

  defp form(name), do: URLSearchParams.new(%{name => "1"})

  defp stream(id, headers \\ %{}) do
    init = [headers: Map.put(headers, "accept", "text/event-stream")]
    response = visit(%{}, init, "?aria-page=#{id}")
    {response.status, response.body && ReadableStream.get_reader(response.body)}
  end

  defp chunk(reader), do: Web.await(ReadableStreamDefaultReader.read(reader))
  defp again(id), do: stream("old/1", %{"last-event-id" => id})

  defp aria_live(id), do: %{"aria-live" => name(id)}

  defp click(id),
    do: visit(%{}, method: "POST", body: form("a"), headers: aria_live(id)).status

  # The timer of a page that waits, or of its next ping, is at its end.
  defp end_timer(page) do
    %{timer: timer} = :sys.get_state(page)
    assert is_integer(Process.read_timer(timer))
    send(page, {:timeout, timer, :page})
  end

  defp waits?(page), do: :sys.get_state(page).stream == nil

  test "the HTML, its stream, and the streams after it have one process, and one init/1" do
    {page, first, html} = load()
    assert html =~ "0"
    {200, reader} = stream(first)
    %{value: text} = chunk(reader)

    # The page did not change: there is only the new name.
    assert [_, id, version] =
             Regex.run(
               ~r/\Aretry: \d+\nid: (.*)\nevent: page\ndata: (.*)\n\nevent: url\ndata: \/\n\n\z/,
               text
             )

    assert version(id) == version and version(first) == version and name(id) != name(first)
    assert_received {:render, ^page}
    refute_received {:render, _page}
    assert click(id) == 204
    assert %{value: "id: " <> text} = chunk(reader)
    [new, text] = String.split(text, "\n", parts: 2)
    assert name(new) == name(id) and text == "data: #{change("1", 1)}\n\n"

    # The connection goes away. The page does its work, and the browser comes back.
    Web.await(ReadableStreamDefaultReader.cancel(reader))
    until(fn -> waits?(page) end)
    assert click(id) == 204
    {200, reader} = again(new)
    %{value: text} = chunk(reader)
    assert text =~ ~r/id: #{new}\nevent: page\n/ and text =~ change("1", 2)

    # The browser did not get that change: the process sends it again.
    {200, reader} = again(new)
    %{value: text} = chunk(reader)
    assert text =~ ~r/id: #{new}\nevent: page\n/ and text =~ change("1", 2)

    assert :pg.get_members(Page, name(id)) == [page]
    refute_received {:init, _page}
  end

  test "a second tab with the same HTML has its own process" do
    {page, id, _html} = load()
    {200, _reader} = stream(id)
    {200, reader} = stream(id)
    assert_received {:init, other}
    assert chunk(reader).value =~ "event: page\ndata: #{version(id)}\n\n"

    # A page of a different server: the browser gets its own version, the new one, and a change.
    {200, reader} = stream("none/1.1.1.1")
    assert chunk(reader).value =~ "/1.1.1.1\nevent: page\ndata: #{version(id)}\n\nid: "
    assert other != page and Process.alive?(page)
  end

  test "a new stream replaces the one that the browser lost" do
    {page, first, _html} = load()
    wait = :sys.get_state(page).timer
    {200, old} = stream(first)
    %{value: text} = chunk(old)
    [_, id] = Regex.run(~r/^id: (.*)$/m, text)
    {200, new} = again(id)
    assert chunk(old).done
    assert chunk(new).value =~ "event: page"

    # The signals of the old stream, also of one that did not ask before.
    state = :sys.get_state(page)
    assert GenServer.call(page, {:pull, make_ref()}) == :end
    GenServer.cast(page, {:end, make_ref()})
    send(page, {:DOWN, make_ref(), :process, self(), :normal})
    send(page, {:timeout, wait, :page})
    assert :sys.get_state(page) == state

    # The process has a monitor only for the new stream, and does not count as a waiting page.
    assert {:monitors, [_request]} = Process.info(page, :monitors)
    refute page in :pg.get_local_members(Page, :waiting)
  end

  test "a page with a stream gets a ping, and then the next one" do
    {page, id, _html} = load()
    {200, reader} = stream(id)
    assert chunk(reader).value =~ "event: page"

    for _ping <- 1..2 do
      ReadableStreamDefaultReader.read(reader)
      until(fn -> :sys.get_state(page).pull end)
      %{timer: timer} = :sys.get_state(page)
      end_timer(page)
      until(fn -> :sys.get_state(page).pull == nil end)
      assert :sys.get_state(page).timer != timer
    end

    # The browser did not ask for more.
    end_timer(page)
    assert click(id) == 410 and Process.alive?(page)
  end

  # A page with a long list. The result has the function that does a form, and gives the next
  # chunk of the stream.
  defp open_rows(headers) do
    fetch = fn query, init ->
      Live.fetch(Rows, Web.Request.new("http://localhost/" <> query, init))
    end

    html = Web.await(Response.text(fetch.("", [])))
    id = id(html)
    accept = Map.put(headers, "accept", "text/event-stream")
    response = fetch.("?aria-page=#{id}", headers: accept)
    reader = ReadableStream.get_reader(response.body)
    first = chunk(reader).value
    [_, name] = Regex.run(~r/id: ([\w-]+)/, first)

    act = fn field ->
      init = [method: "POST", body: form(field), headers: %{"aria-live" => name}]
      assert fetch.("", init).status == 204
      chunk(reader).value
    end

    [page] = :pg.get_members(Page, name)
    encoding = Headers.get(response.headers, "content-encoding")
    %{page: page, name: name, first: first, act: act, encoding: encoding}
  end

  defp decompress(chunk), do: chunk |> :zstd.decompress() |> IO.iodata_to_binary()

  test "a browser that can read Zstandard gets each event in its own frames" do
    plain = open_rows(%{"accept-encoding" => "gzip, deflate"})
    zstd = open_rows(%{"accept-encoding" => "gzip, deflate, br, zstd"})
    assert {plain.encoding, zstd.encoding} == {nil, "zstd"}
    assert decompress(zstd.first) =~ ~r/^retry: \d+\nid: #{zstd.name}\/[\d.]+\nevent: page\n/

    # A small event becomes no smaller: it has a frame with no compression.
    for field <- ["one", "all", "one"] do
      {event, chunk} = {plain.act.(field), zstd.act.(field)}
      assert decompress(chunk) == String.replace(event, plain.name, zstd.name)

      if field == "one",
        do: assert(byte_size(chunk) == byte_size(event) + 12),
        else: assert(byte_size(chunk) * 5 < byte_size(event))
    end
  end

  test "the name of the process is not in a compressed frame with the text of the page" do
    %{act: act, name: name} = open_rows(%{"accept-encoding" => "zstd"})

    <<0x28, 0xB5, 0x2F, 0xFD, 0xA0, size::little-32, _block::24, first::binary-size(size),
      rest::binary>> = act.("all")

    assert first =~ ~r/^id: #{name}\/[\d.]+\n$/
    assert decompress(rest) =~ "row-300"
    refute decompress(rest) =~ name
  end

  test "a browser can refuse Zstandard" do
    for {value, encoding} <- [
          {"zstd", "zstd"},
          {"br;q=1.0, zstd;q=0.5", "zstd"},
          {"zstd;q=0.01", "zstd"},
          {"gzip, zstd; q=0", nil},
          {"zstd;q=0.00, gzip", nil},
          {"xzstd", nil},
          {"", nil}
        ] do
      assert {value, open_rows(%{"accept-encoding" => value}).encoding} == {value, encoding}
    end
  end

  test "a program with no page before gets the full page of its URL as the first event" do
    init = [headers: %{"accept" => "text/event-stream"}]
    response = Live.fetch(Echo, Web.Request.new("http://localhost/?q=tea", init))
    event = chunk(ReadableStream.get_reader(response.body)).value
    assert event =~ "event: page\n"
    assert event =~ ~s(data: <template for="page">) and event =~ "http://localhost/?q=tea"
  end

  test "a page that waits has the parts of a long list in a small form" do
    [one, two] = for _page <- 1..2, do: open_rows(%{})
    base = fn page -> :sys.get_state(page).base end
    parts = base.(one.page)
    end_timer(one.page)
    assert {:packed, data} = base.(one.page)
    assert byte_size(data) * 10 < :erlang.external_size(parts)
    end_timer(one.page)
    assert base.(one.page) == {:packed, data}

    # The same changes as in a page that did not wait.
    for field <- ["one", "all"] do
      change = one.act.(field)
      assert change =~ "<template for="
      assert String.replace(change, one.name, two.name) == two.act.(field)
    end
  end

  test "the parts of a small page stay as they are while it waits" do
    {page, id, _html} = load()
    {200, _reader} = stream(id)
    parts = :sys.get_state(page).base
    assert is_list(parts)
    end_timer(page)
    assert :sys.get_state(page).base == parts
  end

  test "after a link, the page comes back with its new URL" do
    {page, first, _html} = load()
    {200, reader} = stream(first)
    [_, id] = Regex.run(~r/^id: (.*)$/m, chunk(reader).value)
    assert visit(%{}, [headers: %{"aria-live" => name(id)}], "?b=1").status == 204
    assert chunk(reader).value == "event: url\ndata: /?b=1\n\n"
    {200, reader} = again(id)
    assert chunk(reader).value =~ "\nevent: url\ndata: /?b=1\n\n"
    assert_received {:init, ^page}
  end

  test "the version of a change has the document that the browser shows" do
    {_page, first, _html} = load(%{"fault" => "document"})
    {200, reader} = stream(first)
    [_, id] = Regex.run(~r/^id: (.*)$/m, chunk(reader).value)
    document = fn id -> id |> version() |> String.split(".") |> Enum.drop(2) end

    # The click gives a document with a different text, and the browser keeps the old one. A
    # new process then tells the browser to load the page.
    assert click(id) == 204
    "id: " <> text = chunk(reader).value
    [new, change] = String.split(text, "\n", parts: 2)
    assert change == "data: #{change("1", 1)}\n\n"
    assert version(new) != version(id) and document.(new) == document.(id)
  end

  test "a page with no stream stops after a time" do
    {page, id, _html} = load()
    monitor = Process.monitor(page)
    end_timer(page)
    assert_receive {:DOWN, ^monitor, :process, _page, :normal}
    assert click(id) == 410

    # The browser knows only its first URL: the script opens a stream with the current one.
    assert again(id) == {204, nil}
    assert again("none") == {204, nil}
    refute_received {:init, _page}
    assert {200, _reader} = stream(id)
    assert_received {:init, _page}
  end

  test "a process that is killed ends its stream" do
    {page, id, _html} = load()
    {200, reader} = stream(id)
    assert chunk(reader).value =~ "event: page"
    end_of_stream = Task.async(fn -> Process.exit(page, :kill) end)
    assert chunk(reader).done
    Task.await(end_of_stream)
  end

  test "a page that the browser closes stops at once" do
    close = fn id -> visit(%{}, [], "?a=1&aria-closed=#{name(id)}").status end
    {page, first, _html} = load()
    monitor = Process.monitor(page)
    {200, reader} = stream(first)
    [_, id] = Regex.run(~r/^id: (.*)$/m, chunk(reader).value)
    assert close.(first) == 410
    assert close.(id) == 204
    assert_receive {:DOWN, ^monitor, :process, _page, :normal}
    assert chunk(reader).done
    assert close.(id) == 410

    # Before the first stream.
    {page, id, _html} = load()
    assert close.(id) == 204
    refute Process.alive?(page)
  end

  test "a request for HTML leaves no process when it is for no browser" do
    process = fn response ->
      assert_received {:init, page}
      # A form with no script compares its state with the one of the URL.
      receive do: ({:init, ^page} -> :ok), after: (0 -> :ok)
      {Process.alive?(page), response.status}
    end

    assert process.(visit(%{}, method: "HEAD")) == {false, 200}
    assert process.(visit(%{}, method: "POST", body: form("same"))) == {false, 303}
    assert process.(visit(%{}, method: "POST", body: form("a"))) == {true, 200}

    # Too many pages wait for their browser.
    :ok = :pg.join(Page, :waiting, List.duplicate(self(), 1_000))
    response = visit()
    assert process.(response) == {false, 200}
    "/" <> _version = id = id(Web.await(Response.text(response)))
    assert {200, reader} = stream(id)
    assert_received {:init, _page}
    refute chunk(reader).value =~ "<template"
    :ok = :pg.leave(Page, :waiting, List.duplicate(self(), 1_000))
  end

  test "a form that the page resets has the status 205" do
    {page, first, _html} = load()
    {200, reader} = stream(first)
    [_, id] = Regex.run(~r/^id: (.*)$/m, chunk(reader).value)
    send = fn body -> visit(%{}, method: "POST", body: body, headers: aria_live(id)) end
    assert send.(form("a")).status == 204
    assert chunk(reader).value =~ change("1", 1)
    response = send.(URLSearchParams.new(%{"reset" => "1"}))
    assert {response.status, response.body} == {205, nil}
    assert chunk(reader).value =~ change("1", 2)
    assert :sys.get_state(page).state.count == 2

    # With no script, the new page has an empty form.
    response = visit(%{}, method: "POST", body: URLSearchParams.new(%{"reset" => "1"}))
    assert response.status == 200
    assert shows?(Web.await(Response.text(response)), "1", 1)

    assert visit(%{}, method: "POST", body: URLSearchParams.new(%{"reset" => "same"})).status ==
             303
  end

  test "a page with an error of a form keeps it in its stream" do
    html = Web.await(Response.text(visit(%{}, method: "POST", body: form("a"))))
    assert shows?(html, "1", 1)
    {200, reader} = stream(id(html))
    refute chunk(reader).value =~ "<template"
  end

  test "a fault in the first callbacks goes to the request, with no report" do
    log =
      capture_log(fn ->
        for init <- [[], [headers: %{"accept" => "text/event-stream"}]] do
          visit = fn -> visit(%{"fault" => "init"}, init) end
          assert_raise RuntimeError, "a fault in init/1", visit

          # The stack is the one of the callback.
          assert [{Visit, _init, 1, _place} | _stack] =
                   (try do
                      visit.()
                    rescue
                      _error -> __STACKTRACE__
                    end)
        end

        assert catch_throw(visit(%{"fault" => "render"})) == :render
      end)

    assert log == ""
    for _fault <- 1..5, do: assert_received({:init, _page})
  end

  test "a page knows the process of its request, as a task" do
    {page, _id, _html} = load()
    assert hd(:sys.get_state(page).state.callers) == self()

    test = self()
    load = fn -> Live.fetch(Visit, Web.Request.new("http://localhost/"), %{"test" => test}) end
    %{pid: task} = Task.async(load)
    assert_receive {:init, page}
    assert [^task, ^test | _callers] = :sys.get_state(page).state.callers
  end

  test "a page whose request goes away waits for a new stream" do
    {page, id, _html} = load()

    # The process of the request stops before the stream starts, or before its monitor.
    Task.await(Task.async(fn -> stream(id) end))
    until(fn -> waits?(page) end)
  end

  test "a browser that goes away before a write to its stream" do
    {page, id, _html} = load()
    {200, reader} = stream(id)
    chunk(reader)
    ReadableStreamDefaultReader.read(reader)
    until(fn -> :sys.get_state(page).pull end)

    # The ping is before the message about the end of the stream.
    %{timer: timer} = :sys.get_state(page)
    :erlang.suspend_process(page)
    send(page, {:timeout, timer, :page})
    Web.await(ReadableStreamDefaultReader.cancel(reader))
    :erlang.resume_process(page)
    until(fn -> waits?(page) end)
  end

  test "a process that stopped, but is in the list, gives the status 410" do
    {page, id, _html} = load()
    :ok = :sys.suspend(Page)
    Process.exit(page, :kill)
    until(fn -> not Process.alive?(page) end)
    assert :pg.get_members(Page, name(id)) == [page]
    assert click(id) == 410
    :ok = :sys.resume(Page)
  end

  test "a page that stops before it takes a form gives the status 410", %{url: url} do
    page = open(url <> "/products", :a)
    name = page.headers["aria-live"]
    [process] = :pg.get_members(Page, name)
    :erlang.suspend_process(process)
    close = Task.async(fn -> Page.close(name) end)
    until(fn -> Process.info(process, :message_queue_len) == {:message_queue_len, 1} end)
    form = Task.async(fn -> Page.submit(name, %{"more" => "1"}) end)
    until(fn -> Process.info(process, :message_queue_len) == {:message_queue_len, 2} end)
    :erlang.resume_process(process)
    assert {Task.await(close), Task.await(form)} == {204, 410}
    assert Shop.Products.get("1").stock == 5
  end

  test "the process of a page waits when the connection ends", %{url: url} do
    page = open(url <> "/products", :a)
    [process] = :pg.get_members(Page, page.headers["aria-live"])
    AbortController.abort(page.abort)

    # The server finds the closed connection when it writes. The timer is the one of that
    # stream: the process can start to wait at any time, and then has a different timer.
    until(fn ->
      %{stream: stream, timer: timer} = :sys.get_state(process)
      if stream, do: send(process, {:timeout, timer, :page})
      stream == nil
    end)

    assert {204, ""} = post(url <> "/products", %{"more" => "1"}, page.headers)

    close = url <> "/products?aria-closed=" <> page.headers["aria-live"]
    assert {204, "", _headers} = request(close)

    assert {410, ""} = post(url <> "/products", %{"more" => "1"}, page.headers)
  end

  @tag :capture_log
  test "a fault ends the stream, and the browser gets a new page", %{url: url} do
    url = url <> "/echo/1"
    page = open(url, :a)
    assert {500, _text} = post(url, %{"file" => "no file"}, page.headers)
    assert_receive {:a, "end"}
    assert {410, ""} = post(url, %{"a" => "1"}, page.headers)

    page = open(url, :b)
    assert {204, ""} = post(url, %{"a" => "1"}, page.headers)
    assert_receive {:b, "change", html}
    assert text(html) =~ ~s(log: [%{"a" => "1"}])
  end

  test "the page has the script, and gives it", %{url: url} do
    lines = "priv/static/live.js" |> File.read!() |> String.split("\n")
    file = lines |> Enum.reject(&(&1 =~ ~r{^ *//})) |> Enum.join("\n")
    refute file =~ "// "
    file = ~s[(() => {\n"use strict";\n#{file}})();\n]

    for path <- ["/products", "/text"] do
      assert {200, html, _headers} = request(url <> path <> "?q=tea")
      assert [[_all, query]] = Regex.scan(~r/<script defer src="(.*?)">/, html)
      assert {200, ^file, headers} = request(url <> path <> query)
      assert Headers.get(headers, "content-type") == "text/javascript"
      assert Headers.get(headers, "cache-control") == "public, max-age=31536000, immutable"
    end

    # A page of an old version of the library.
    assert {200, ^file, headers} = request(url <> "/products?aria-script=old")
    assert Headers.get(headers, "cache-control") == "no-cache"
    assert {200, html, _headers} = request(url <> "/products?q=1&aria-script=")
    assert html =~ "<h1>Products</h1>"
  end

  test "a page is a plug with options, and its callback gets only a context" do
    assert Echo.init([]) == []
    assert Echo.init(:options) == :options
    assert Text.place(%{}) == nil
  end

  test "a page is a handler of Web" do
    response = Echo.fetch(Web.Request.new("http://localhost/echo"), nil)
    assert Web.await(Response.text(response)) =~ "params: %{}"

    # The first request of the module is a form.
    true = :code.delete(Echo)
    :code.purge(Echo)
    body = URLSearchParams.new(%{"a" => "1"})
    request = Web.Request.new("http://localhost/echo", method: "POST", body: body)
    assert Live.fetch(Echo, request).status == 200
  end
end
