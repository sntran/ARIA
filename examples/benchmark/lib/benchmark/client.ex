defmodule Benchmark.Client do
  @moduledoc """
  A page in a small browser with no screen. It opens the page with raw TCP connections, and
  sends the header fields of Chrome, thus the number of bytes is the true one. It does the
  same steps as the script of each library:

    * ARIA: the HTML, a stream of server-sent events, and a `POST` for each form;
    * LiveView: the HTML, a WebSocket, a join, and a message for each event.
  """

  import Bitwise

  defstruct [
    :library,
    :port,
    :path,
    :cookie,
    :stream,
    :requests,
    :name,
    :version,
    :join,
    rest: "",
    events: "",
    ref: 4
  ]

  @agent ~s|Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36|
  @brands ~s|"Chromium";v="158", "Not_A Brand";v="24", "Google Chrome";v="158"|

  @doc "Opens a page, and waits until it is live. `path` has no name of the library."
  def open(library, port, path) do
    path = "/#{library}#{path}"
    page = %__MODULE__{library: library, port: port, path: path, requests: connect(port)}
    # The browser has the cookie from a visit before.
    page = %{page | cookie: cookie(port)}
    {200, _headers, html} = get(page, path, navigation())
    live(page, html)
  end

  # The HTML and the stream use one connection, and the forms use a second one.
  defp live(%{library: :aria} = page, html) do
    [_, id] = Regex.run(~r/<aria-live page="(.*?)">/, html)
    stream = page.requests
    fields = ["Accept: text/event-stream\r\nCache-Control: no-cache\r\n", fetch("cors")]
    send!(stream, request("GET", page, page.path <> mark(page) <> "aria-page=" <> id, fields))
    {head, rest} = head(stream, "")
    true = head =~ "text/event-stream"
    {event, page} = event(%{page | stream: stream, rest: rest})
    [_, name, version] = Regex.run(~r/^id: (.*?)\/(.*)\nevent: page$/m, event)
    %{page | name: name, version: version, requests: connect(page.port)}
  end

  defp live(%{library: :live_view} = page, html) do
    [_, token] = Regex.run(~r/name="csrf-token" content="(.*?)"/, html)

    [_, id, session, static] =
      Regex.run(~r/id="(phx-.*?)".*? data-phx-session="(.*?)" data-phx-static="(.*?)"/, html)

    params = %{_csrf_token: token, _mounts: 0, _mount_attempts: 0}
    url = "http://localhost:#{page.port}#{page.path}"
    join = %{url: url, params: params, session: session, static: static, sticky: false}
    join(%{page | name: "lv:" <> id, join: join}, join)
  end

  defp join(page, %{params: %{_csrf_token: token}} = join) do
    stream = connect(page.port)
    query = URI.encode_query(_csrf_token: token, _mounts: 0, _mount_attempts: 0, vsn: "2.0.0")

    fields = """
    Pragma: no-cache\r
    Cache-Control: no-cache\r
    Upgrade: websocket\r
    Origin: http://localhost:#{page.port}\r
    Sec-WebSocket-Version: 13\r
    Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r
    Sec-WebSocket-Extensions: permessage-deflate; client_max_window_bits\r
    """

    request = request("GET", page, "/live/websocket?" <> query, fields)
    send!(stream, String.replace(request, "Connection: keep-alive", "Connection: Upgrade"))
    {"HTTP/1.1 101" <> _head, rest} = head(stream, "")
    %{page | stream: stream, rest: rest} |> push("phx_join", join) |> reply()
  end

  @doc """
  Does one action, and waits for its change:

    * `{:click, name, value}` - a click on a button;
    * `{:send, fields}` - a form;
    * `{:show, query}` - a different URL of the page, for a search or a link.
  """
  def act(%{library: :aria} = page, {:show, query}) do
    path = page.path |> String.split("?") |> hd()
    page = %{page | path: path <> query}
    {204, _headers, ""} = get(page, page.path, ["aria-live: #{page.name}\r\n" | any()])
    wait(page, "event: url\n")
  end

  def act(%{library: :aria} = page, action) do
    form(page, action)
    wait(page, "<template for=")
  end

  def act(page, {:show, "?q=" <> query}),
    do: page |> event("search", "form", "q=" <> query) |> reply()

  def act(page, {:show, query}) do
    path = page.path |> String.split("?") |> hd()
    url = "http://localhost:#{page.port}#{path}#{query}"
    page |> push("live_patch", %{url: url}) |> reply()
  end

  def act(page, {:click, name, value}) do
    value = if value, do: %{id: value, value: ""}, else: %{value: ""}
    page |> event(name, "click", value) |> reply()
  end

  def act(page, {:send, fields}),
    do: page |> event("send", "form", URI.encode_query(fields)) |> reply()

  defp event(page, name, type, value),
    do: push(page, "event", %{type: type, event: name, value: value})

  # A form of ARIA. The status is 204, or 205 after a reset.
  defp form(page, action) do
    body =
      case action do
        {:click, name, value} -> URI.encode_query([{name, value}])
        {:send, fields} -> URI.encode_query(fields)
      end

    fields = [
      "Content-Length: #{byte_size(body)}\r\n",
      "Content-Type: application/x-www-form-urlencoded;charset=UTF-8\r\n",
      "Origin: http://localhost:#{page.port}\r\naria-live: #{page.name}\r\n" | any()
    ]

    send!(page.requests, [request("POST", page, page.path, fields), body])
    {status, _headers, ""} = response(page.requests)
    true = status in [204, 205]
  end

  @doc "Waits for a change that a different user made. The page has it at the end."
  def wait(%{library: :aria} = page, text) do
    {event, page} = event(page)
    if event =~ text, do: page, else: wait(page, text)
  end

  def wait(page, text) do
    {message, rest} = message(page.stream, page.rest)
    page = %{page | rest: rest}
    if message =~ text, do: page, else: wait(page, text)
  end

  @doc "As `wait/2`, but gives `nil` after a short time with no data."
  def try_wait(page, text) do
    case :gen_tcp.recv(page.stream, 0, 100) do
      {:ok, data} -> wait(%{page | rest: page.rest <> data}, text)
      {:error, :timeout} -> nil
    end
  end

  @doc """
  The connection of the stream goes away, and the page comes back by itself. The counter of
  `bytes/1` starts again.
  """
  def lose(%{library: :aria} = page) do
    :gen_tcp.close(page.stream)
    page = %{page | stream: connect(page.port), requests: connect(page.port), events: ""}

    fields = [
      "Accept: text/event-stream\r\nCache-Control: no-cache\r\n",
      "Last-Event-ID: #{page.name}/#{page.version}\r\n",
      fetch("cors")
    ]

    send!(page.stream, request("GET", page, page.path <> mark(page) <> "aria-page=old/0", fields))
    {head, rest} = head(page.stream, "")
    true = head =~ "text/event-stream"
    {event, page} = event(%{page | rest: rest})
    true = event =~ page.name
    page
  end

  # LiveView joins again with the tokens of the HTML.
  def lose(page) do
    :gen_tcp.close(page.stream)
    join(%{page | requests: connect(page.port), rest: "", ref: 4}, page.join)
  end

  @doc "Closes the page, as the user does."
  def close(%{library: :aria} = page) do
    {204, _headers, ""} = get(page, page.path <> mark(page) <> "aria-closed=" <> page.name, any())
    for socket <- [page.requests, page.stream], do: :gen_tcp.close(socket)
  end

  def close(page), do: for(socket <- [page.requests, page.stream], do: :gen_tcp.close(socket))

  @doc "The bytes of the page on the wire: sent and received."
  def bytes(page) do
    for socket <- [page.requests, page.stream], reduce: {0, 0} do
      {sent, received} ->
        {:ok, [send_oct: more_sent, recv_oct: more]} =
          :inet.getstat(socket, [:send_oct, :recv_oct])

        {sent + more_sent, received + more}
    end
  end

  @doc "The size of a script, as the browser gets it."
  def script(library, port) do
    page = %__MODULE__{
      library: library,
      port: port,
      path: "/",
      cookie: "",
      requests: connect(port)
    }

    path =
      if library == :aria do
        {200, _headers, html} = get(page, "/aria/counter", navigation())
        [_, path] = Regex.run(~r/<script type="module" src="(.*?)">/, html)
        "/aria/counter" <> path
      else
        "/live_view.js"
      end

    {_sent, before} = bytes(%{page | stream: page.requests})
    {200, _headers, _script} = get(page, path, any())
    {_sent, now} = bytes(%{page | stream: page.requests})
    :gen_tcp.close(page.requests)
    # The two sockets of `bytes/1` are one here.
    div(now - before, 2)
  end

  # HTTP

  defp connect(port) do
    options = [:binary, active: false, nodelay: true, buffer: 65_536]
    {:ok, socket} = :gen_tcp.connect({127, 0, 0, 1}, port, options)
    socket
  end

  # The cookie of the session, as the user has it after the first page.
  defp cookie(port) do
    with nil <- :persistent_term.get({__MODULE__, port}, nil) do
      page = %__MODULE__{port: port, path: "/", cookie: "", requests: connect(port)}
      {200, headers, _html} = get(page, "/live_view/counter", navigation())
      :gen_tcp.close(page.requests)
      [_, cookie] = Regex.run(~r/set-cookie: (.*?);/, headers)
      :persistent_term.put({__MODULE__, port}, cookie)
      cookie
    end
  end

  defp get(page, path, fields) do
    send!(page.requests, request("GET", page, path, fields))
    response(page.requests)
  end

  defp request(method, page, path, fields) do
    IO.iodata_to_binary([
      "#{method} #{path} HTTP/1.1\r\nHost: localhost:#{page.port}\r\nConnection: keep-alive\r\n",
      ~s|sec-ch-ua: #{@brands}\r\nsec-ch-ua-mobile: ?0\r\nsec-ch-ua-platform: "Linux"\r\n|,
      "User-Agent: #{@agent}\r\n",
      fields,
      "Accept-Encoding: gzip, deflate, br, zstd\r\nAccept-Language: en-US,en;q=0.9\r\n",
      if(page.cookie == "", do: [], else: "Cookie: #{page.cookie}\r\n"),
      "\r\n"
    ])
  end

  defp navigation do
    "Upgrade-Insecure-Requests: 1\r\n" <>
      "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8\r\n" <>
      "Sec-Fetch-Site: none\r\nSec-Fetch-Mode: navigate\r\nSec-Fetch-User: ?1\r\nSec-Fetch-Dest: document\r\n"
  end

  defp any, do: ["Accept: */*\r\n", fetch("cors")]

  defp fetch(mode),
    do: "Sec-Fetch-Site: same-origin\r\nSec-Fetch-Mode: #{mode}\r\nSec-Fetch-Dest: empty\r\n"

  defp mark(page), do: if(page.path =~ "?", do: "&", else: "?")

  defp response(socket) do
    {"HTTP/1.1 " <> <<status::binary-size(3)>> <> _ = head, rest} = head(socket, "")

    body =
      case Regex.run(~r/content-length: (\d+)/, head) do
        [_, length] -> read(socket, rest, String.to_integer(length))
        nil -> ""
      end

    body = if head =~ "content-encoding: zstd", do: :zstd.decompress(body), else: body
    {String.to_integer(status), head, IO.iodata_to_binary(body)}
  end

  defp head(socket, text) do
    case String.split(text, "\r\n\r\n", parts: 2) do
      [head, rest] -> {head, rest}
      [_part] -> head(socket, text <> receive!(socket))
    end
  end

  defp read(_socket, text, length) when byte_size(text) >= length, do: text
  defp read(socket, text, length), do: read(socket, text <> receive!(socket), length)

  # An event of the stream. Each chunk has complete events, and complete frames of Zstandard.
  defp event(page) do
    case String.split(page.events, "\n\n", parts: 2) do
      [event, events] ->
        {event, %{page | events: events}}

      [events] ->
        {chunk, rest} = chunk(page.stream, page.rest)
        events = IO.iodata_to_binary([events, :zstd.decompress(chunk)])
        event(%{page | events: events, rest: rest})
    end
  end

  defp chunk(socket, text) do
    case String.split(text, "\r\n", parts: 2) do
      [size, rest] ->
        size = String.to_integer(size, 16)
        <<chunk::binary-size(^size), "\r\n", rest::binary>> = all(socket, rest, size + 2)
        {chunk, rest}

      [_part] ->
        chunk(socket, text <> receive!(socket))
    end
  end

  # The parts of a large chunk become one binary at the end.
  defp all(socket, text, size),
    do: IO.iodata_to_binary([text | parts(socket, size - byte_size(text))])

  defp parts(_socket, size) when size <= 0, do: []

  defp parts(socket, size) do
    part = receive!(socket)
    [part | parts(socket, size - byte_size(part))]
  end

  # WebSocket

  defp push(page, event, payload) do
    ref = Integer.to_string(page.ref)
    text = JSON.encode!(["4", ref, page.name, event, payload])
    mask = <<1, 2, 3, 4>>
    length = byte_size(text)

    size =
      cond do
        length < 126 -> <<1::1, length::7>>
        length < 65_536 -> <<1::1, 126::7, length::16>>
      end

    send!(page.stream, [<<1::1, 0::3, 1::4>>, size, mask, mask(text, 0)])
    %{page | ref: page.ref + 1}
  end

  defp mask(<<byte, rest::binary>>, at), do: [bxor(byte, rem(at, 4) + 1) | mask(rest, at + 1)]
  defp mask("", _at), do: []

  # The answer of the server to the last message. A patch of the URL can come before it.
  defp reply(page) do
    {message, rest} = message(page.stream, page.rest)
    page = %{page | rest: rest}

    case Regex.run(~r/"phx_reply",\{"status":"(.*?)"/, message) do
      [_, "ok"] -> page
      nil -> reply(page)
    end
  end

  defp message(socket, <<1::1, 0::3, 1::4, 0::1, 126::7, size::16, rest::binary>>),
    do: part(socket, rest, size)

  defp message(socket, <<1::1, 0::3, 1::4, 0::1, 127::7, size::64, rest::binary>>),
    do: part(socket, rest, size)

  defp message(socket, <<1::1, 0::3, 1::4, 0::1, size::7, rest::binary>>) when size < 126,
    do: part(socket, rest, size)

  defp message(socket, text), do: message(socket, text <> receive!(socket))

  defp part(socket, text, size) do
    <<message::binary-size(^size), rest::binary>> = read(socket, text, size)
    {message, rest}
  end

  defp send!(socket, data), do: :ok = :gen_tcp.send(socket, data)

  defp receive!(socket) do
    {:ok, data} = :gen_tcp.recv(socket, 0, 30_000)
    data
  end
end
