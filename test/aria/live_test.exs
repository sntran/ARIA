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

  alias ARIA.Live
  alias ARIA.Live.Page
  alias ARIA.Test.Echo
  alias ARIA.Test.Text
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
  defp open(url, tag, version \\ nil) do
    {200, html, _headers} = request(url)
    [_, shown] = Regex.run(~r/<aria-live version="([\d.]+)"/, html)
    test = self()
    mark = if url =~ "?", do: "&", else: "?"
    url = "#{url}#{mark}aria-version=#{version || shown}"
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

  defp event([first | lines], tell) do
    # Only a change has an identifier: its version.
    type =
      case first do
        "event: " <> type -> type
        "id: " <> _version -> "change"
      end

    tell.(type, Enum.map_join(lines, "\n", fn "data: " <> line -> line end))
  end

  defp headers(tag) do
    assert_receive {^tag, "page", data}
    [name, _document] = String.split(data, " ")
    %{"aria-live" => name}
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
    assert {204, ""} = post(url, %{"action" => "add", "name" => "<b>\r\n1\r2\n3"}, page.headers)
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
    [_, page, document] = Regex.run(~r/version="(\d+)\.\d+\.(\d+)\./, html)
    open(url <> "/products", :a, "#{page}.1.#{document}.1")
    assert_receive {:a, "change", ~s(<template for="document.1">) <> places}
    assert places =~ ~s(<template for="2">) and places =~ change("3", "")
    open(url <> "/products?q=tea", :b, "1.1.1.1")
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

  test "a page stops when its request goes away before the stream starts" do
    before = :pg.which_groups(Page)
    headers = %{"accept" => "text/event-stream"}
    request = Web.Request.new("http://localhost/text", headers: headers)

    fn ->
      Live.fetch(Text, request)
      assert [name] = :pg.which_groups(Page) -- before
      :pg.get_members(Page, name)
    end
    |> Task.async()
    |> Task.await()
    |> then(fn [process] -> until(fn -> not Process.alive?(process) end) end)
  end

  test "a request that went away before the page has its stream" do
    context = %{request: nil, url: Web.URL.new("http://localhost/"), params: %{}, assigns: %{}}
    owner = spawn(fn -> :ok end)
    until(fn -> not Process.alive?(owner) end)
    {:ok, process} = GenServer.start(Page, {"early", owner, Text, context, {"", ""}})
    monitor = Process.monitor(process)
    assert_receive {:DOWN, ^monitor, :process, _process, reason}
    assert reason in [:normal, :noproc]
  end

  test "a browser that goes away before a write to its stream" do
    request = Web.Request.new("http://localhost/", headers: %{"accept" => "text/event-stream"})
    before = :pg.which_groups(Page)
    reader = ReadableStream.get_reader(Live.fetch(Text, request).body)
    Web.await(ReadableStreamDefaultReader.read(reader))
    [process] = :pg.get_members(Page, hd(:pg.which_groups(Page) -- before))
    ReadableStreamDefaultReader.read(reader)
    until(fn -> :sys.get_state(process).asked end)

    # The ping is before the message about the end of the stream.
    monitor = Process.monitor(process)
    :erlang.suspend_process(process)
    send(process, :ping)
    Web.await(ReadableStreamDefaultReader.cancel(reader))
    :erlang.resume_process(process)
    assert_receive {:DOWN, ^monitor, :process, _process, :normal}
  end

  test "a page that stops before it takes a form gives the status 410", %{url: url} do
    page = open(url <> "/products", :a)
    name = page.headers["aria-live"]
    [process] = :pg.get_members(Page, name)
    :erlang.suspend_process(process)
    GenServer.cast(process, :stop)
    {:message_queue_len, before} = Process.info(process, :message_queue_len)
    form = Task.async(fn -> Page.submit(name, %{"more" => "1"}) end)
    until(fn -> Process.info(process, :message_queue_len) == {:message_queue_len, before + 1} end)
    :erlang.resume_process(process)
    assert Task.await(form) == 410
    assert Shop.Products.get("1").stock == 5
  end

  test "the process of a page stops with its stream", %{url: url} do
    page = open(url <> "/products", :a)
    [process] = :pg.get_members(Page, page.headers["aria-live"])
    monitor = Process.monitor(process)
    AbortController.abort(page.abort)

    # The server finds the closed connection when it writes.
    until(fn ->
      send(process, :ping)
      not Process.alive?(process)
    end)

    assert_receive {:DOWN, ^monitor, :process, _process, :normal}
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
    file = File.read!("priv/static/live.js")

    for path <- ["/products", "/text"] do
      assert {200, html, _headers} = request(url <> path <> "?q=tea")
      assert [[_all, query]] = Regex.scan(~r/<script type="module" src="(.*?)">/, html)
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
