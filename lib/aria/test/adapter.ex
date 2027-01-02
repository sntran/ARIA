defmodule ARIA.Test.Adapter do
  @moduledoc false
  # The connection of a request in a test. It sends each part of the response to the process of
  # the tab, as a server sends it to a browser. The other functions are the ones of `Plug.Test`.
  @behaviour Plug.Conn.Adapter

  alias Plug.Adapters.Test.Conn, as: TestConn

  alias Web.Headers
  alias Web.Request
  alias Web.URL

  @doc """
  Sends a request of a tab, and waits for the start of its response. The result has the status,
  the headers, a reference, and the tab with its cookies and its connection for the next request.

  This process then gets `{ref, :chunk, text}` for each part of the body, and `{ref, :end}`. A
  fault of the plug is an exception `{:fault, kind, reason, stack}` or this message.
  """
  def request(tab, method, url, headers, body) do
    ref = make_ref()
    callers = [self() | Process.get(:"$callers", [])]
    {type, body} = encode(body)
    conn = conn(tab, if(type, do: Map.put(headers, "content-type", type), else: headers))
    target = URL.pathname(url) <> URL.search(url)
    start = [{self(), ref}, callers, tab.plug, conn, method, target, body]
    spawn_link(__MODULE__, :call, start)

    receive do
      {^ref, :response, status, headers} ->
        {cookies, conn} = cookies(tab, headers)
        {status, Headers.new(headers), ref, %{tab | cookies: cookies, conn: conn}}

      {^ref, :fault, kind, reason, stack} ->
        throw({:fault, kind, reason, stack})

      {^ref, :end} ->
        throw({:error, "The plug sent no response to #{method} #{target}."})
    end
  end

  @doc false
  def call({tab, ref}, callers, {plug, options}, conn, method, target, body) do
    Process.put(:"$callers", callers)
    %{adapter: {TestConn, state}} = conn = TestConn.conn(conn, method, target, body)
    plug.call(%{conn | adapter: {__MODULE__, {tab, ref, state}}}, plug.init(options))
    send(tab, {ref, :end})
  catch
    kind, reason -> send(tab, fault(ref, kind, reason, __STACKTRACE__))
  end

  defp fault(ref, :error, %{__struct__: Plug.Conn.WrapperError} = error, _stack),
    do: fault(ref, error.kind, error.reason, error.stack)

  # The process of the page stopped, for example with a fault in `c:ARIA.Live.submit/2`.
  defp fault(ref, :exit, {reason, {GenServer, :call, _arguments}}, _stack),
    do: Tuple.insert_at(reason(reason), 0, ref)

  defp fault(ref, kind, reason, stack), do: {ref, :fault, kind, reason, stack}

  @doc "The fault for the reason of the exit of a process."
  def reason({reason, [_ | _] = stack}), do: {:fault, :error, reason, stack}
  def reason(reason), do: {:fault, :exit, reason, []}

  defp encode(nil), do: {nil, nil}

  defp encode(body) do
    request = Request.new("http://localhost", method: "POST", body: body)
    {Headers.get(request.headers, "content-type"), Web.await(Request.text(request))}
  end

  defp conn(tab, headers) do
    headers = Map.put(headers, "sec-fetch-site", if(tab.url, do: "same-origin", else: "none"))
    cookies = Enum.map_join(tab.cookies, "; ", fn {name, value} -> "#{name}=#{value}" end)
    headers = if cookies == "", do: headers, else: Map.put(headers, "cookie", cookies)

    Enum.reduce(headers, tab.conn, fn {name, value}, conn ->
      Plug.Conn.put_req_header(conn, name, value)
    end)
  end

  # After the first cookie, a session of `Plug.Test.init_test_session/2` is in it.
  defp cookies(tab, headers) do
    case for {"set-cookie", cookie} <- headers, do: cookie do
      [] ->
        {tab.cookies, tab.conn}

      cookies ->
        session = [:plug_session, :plug_session_fetch, :plug_session_info]
        conn = %{tab.conn | private: Map.drop(tab.conn.private, session)}
        {Enum.reduce(cookies, tab.cookies, &cookie/2), conn}
    end
  end

  defp cookie(cookie, cookies) do
    [pair | attributes] = String.split(cookie, ";")
    [name, value] = String.split(pair, "=", parts: 2)

    if " max-age=0" in Enum.map(attributes, &String.downcase/1),
      do: Map.delete(cookies, name),
      else: Map.put(cookies, name, value)
  end

  @impl true
  def send_resp({tab, ref, state}, status, headers, body) do
    {:ok, body, state} = TestConn.send_resp(state, status, headers, body)
    response(tab, ref, status, headers, body)
    {:ok, body, {tab, ref, state}}
  end

  @impl true
  def send_file({tab, ref, state}, status, headers, path, offset, length) do
    {:ok, body, state} = TestConn.send_file(state, status, headers, path, offset, length)
    response(tab, ref, status, headers, body)
    {:ok, body, {tab, ref, state}}
  end

  defp response(tab, ref, status, headers, body) do
    send(tab, {ref, :response, status, headers})
    send(tab, {ref, :chunk, body})
  end

  @impl true
  def send_chunked({tab, ref, state}, status, headers) do
    {:ok, body, state} = TestConn.send_chunked(state, status, headers)
    send(tab, {ref, :response, status, headers})
    {:ok, body, {tab, ref, state}}
  end

  @impl true
  def chunk({tab, ref, _state}, body) do
    send(tab, {ref, :chunk, IO.iodata_to_binary(body)})
    :ok
  end

  @impl true
  def read_req_body({tab, ref, state}, options) do
    {tag, body, state} = TestConn.read_req_body(state, options)
    {tag, body, {tab, ref, state}}
  end

  @impl true
  def inform({_tab, _ref, state}, status, headers), do: TestConn.inform(state, status, headers)

  @impl true
  def upgrade({_tab, _ref, _state}, _protocol, _options), do: {:error, :not_supported}

  @impl true
  def get_peer_data({_tab, _ref, state}), do: TestConn.get_peer_data(state)

  @impl true
  def get_sock_data({_tab, _ref, state}), do: TestConn.get_sock_data(state)

  @impl true
  def get_ssl_data({_tab, _ref, state}), do: TestConn.get_ssl_data(state)

  @impl true
  def get_http_protocol({_tab, _ref, state}), do: TestConn.get_http_protocol(state)
end
