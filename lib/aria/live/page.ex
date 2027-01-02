defmodule ARIA.Live.Page do
  @moduledoc false
  # The process of one open page, with its state and the page that the browser shows. Each
  # form, command, link, and message of a channel comes to it: thus they change the state
  # one after the other. The specification is `tla/LivePage.tla`.
  #
  # The process makes the first HTML, and then waits for the stream of the browser. Thus
  # `init/1` runs one time. After a lost connection, it waits again: the browser connects by
  # itself, and its header field `Last-Event-ID` has the name of the process.
  #
  # The process sends a change only when the stream asks for it. A browser that reads
  # slowly gets one change for many events, and no queue grows.
  #
  # A promise in the state becomes its value. While the state of the first HTML has one, the
  # response of the HTML stays open, and is the stream of the page: each change goes to its
  # end. The stream of events takes its place. The specification is `tla/FirstPage.tla`.
  use GenServer

  alias ARIA.Live
  alias ARIA.Live.Changes
  alias Web.BroadcastChannel
  alias Web.Promise
  alias Web.ReadableStream
  alias Web.ReadableStreamDefaultController
  alias Web.Response
  alias Web.URL

  # A comment finds a page that went away with no message, and tells a proxy that the
  # connection is in use. The HTML Standard recommends one each 15 seconds.
  @ping 15_000

  # The time that a request waits for the work of the process, and that the first HTML waits
  # for its promises.
  @timeout 30_000

  # The time that a process with no stream waits for its browser.
  @wait 15_000

  # After this time with no event, the process gives the memory of its last work back.
  @idle 5_000

  # Parts with more bytes than this are compressed while the page waits.
  @large 10_000

  # An event with fewer bytes than this does not become smaller.
  @small 1_000

  # A program that is not a browser never connects. When this number of pages wait for their
  # first stream, a request for HTML leaves no process: the connection then makes a new one.
  @max_waiting 1_000

  @doc """
  The first HTML of a page. `fields` are the ones of a form with no script, or `nil`. The
  result is `{:html, html}`, or `:redirect` when the URL gives the state after the form.

  `{:html, html, stream}` is the HTML of a state with a promise. `html_stream/2` gives its
  body, with the values that come later.
  """
  def html(module, context, fields) do
    keep =
      cond do
        context.request.method == "HEAD" -> :no
        length(:pg.get_local_members(__MODULE__, :waiting)) < @max_waiting -> :yes
        true -> :all
      end

    start(module, context, {:html, self(), fields, keep})
  end

  @doc "The body of the first HTML, with the values that come later at its end."
  def html_stream({_page, _ref} = opened, html, zstd) do
    {html, last} = split(html)
    body(opened, html, last, zstd)
  end

  # The script and the late values go in front of the end tag of the body.
  defp split(html) do
    case :binary.matches(html, ["</body>", "</BODY>"]) do
      [] ->
        {html <> Live.script_tag(:now), ""}

      matches ->
        {at, _size} = List.last(matches)
        <<html::binary-size(^at), last::binary>> = html
        {html <> Live.script_tag(:now), last}
    end
  end

  @doc """
  The response with the events of a page. `id` is `NAME/VERSION`: the process that made the
  page, and the version that the browser shows. `last` is the same of a browser that
  connects again by itself. The result is `nil` when that process went away: the browser
  knows only its first URL, thus its script must open a new stream.

  `zstd` is `true` for a browser that can read a compressed stream.
  """
  def open(module, context, id, last, zstd) do
    case connect(last || id) do
      nil when last != nil -> nil
      nil -> module |> start(context, {:open, self(), version(id)}) |> stream(zstd)
      opened -> stream(opened, zstd)
    end
  end

  defp connect(id) do
    case call(name(id), {:connect, self(), version(id)}) do
      {_page, _stream} = opened -> opened
      410 -> nil
    end
  end

  defp name(id), do: id |> String.split("/") |> List.first()
  defp version(id), do: id |> String.split("/") |> List.last()

  defp stream(opened, zstd) do
    headers = %{"content-type" => "text/event-stream", "cache-control" => "no-store"}
    headers = if zstd, do: Map.put(headers, "content-encoding", "zstd"), else: headers
    Response.new(body(opened, "", "", zstd), headers: headers)
  end

  # The stream asks for a text, and waits for it. Thus each end of the process, also with no
  # time for a last step, ends the stream.
  defp body({page, stream}, first, last, zstd) do
    send = &ReadableStreamDefaultController.enqueue(&1, encode({"", &2, ""}, zstd))

    source = %{
      start: fn controller -> if first != "", do: send.(controller, first) end,
      pull: fn controller ->
        case pull(page, stream) do
          :end ->
            if last != "", do: send.(controller, last)
            ReadableStreamDefaultController.close(controller)

          event ->
            ReadableStreamDefaultController.enqueue(controller, encode(event, zstd))
        end
      end,
      cancel: fn _reason -> GenServer.cast(page, {:end, stream}) end
    }

    ReadableStream.new(source, high_water_mark: 0)
  end

  # The browser shows an event when it has its last byte, thus each event has its own frames
  # of Zstandard (RFC 8878). The name of the process is never in one frame with the text of a
  # user: the size of this frame would tell if the text has a part of the name.
  defp encode({first, html, last}, false), do: IO.iodata_to_binary([first, html, last])

  defp encode({first, html, last}, true) do
    if IO.iodata_length(html) < @small,
      do: IO.iodata_to_binary(frame([first, html, last])),
      else: IO.iodata_to_binary([frame(first), :zstd.compress(html), frame(last)])
  end

  # A frame with one block, and no compression.
  defp frame(text) do
    size = IO.iodata_length(text)
    [<<0xFD2FB528::little-32, 0xA0, size::little-32, size * 8 + 1::little-24>>, text]
  end

  # Most pages have nothing to do for most of the time. After a short time the connection
  # hibernates: it then keeps only its stack in the memory.
  defp pull(page, stream) do
    request = :gen_server.send_request(page, {:pull, stream})

    answer =
      with :timeout <- :gen_server.wait_response(request, @idle) do
        :erlang.hibernate()
        :gen_server.receive_response(request, :infinity)
      end

    case answer do
      {:reply, event} -> event
      {:error, _reason} -> :end
    end
  end

  @doc """
  Gives the fields of a form to the page with this name. The result is a status: 204, 205
  when the browser must reset the form, or 410 for a page with no process.
  """
  def submit(name, fields), do: call(name, {:submit, fields})

  @doc """
  Shows a different URL in the page with this name. The status is 205 when the new page
  has a different document: the browser then loads it.
  """
  def show(name, module, context), do: call(name, {:show, module, context})

  @doc "Stops the process of a page that the browser closed."
  def close(name), do: call(name, :close)

  defp call(name, request) do
    case :pg.get_members(__MODULE__, name) do
      [page] -> GenServer.call(page, request, @timeout)
      [] -> 410
    end
  catch
    # The process stopped before it took the request. After a fault, the request can have
    # done its work: the exit then goes to the caller.
    :exit, {reason, _call} when reason in [:noproc, :normal] -> 410
  end

  # The process runs all callbacks of the page. A fault in the first ones goes to the request,
  # as if they run there. As in a `Task`, the callers let a test give its database connection.
  defp start(module, context, work) do
    callers = [self() | Process.get(:"$callers", [])]

    case :proc_lib.start(__MODULE__, :run, [module, context, work, callers]) do
      {:fault, kind, reason, stack} -> :erlang.raise(kind, reason, stack)
      answer -> answer
    end
  end

  @doc false
  def run(module, context, work, callers) do
    Process.put(:"$callers", callers)

    case begin(module, context, work) do
      {answer, nil} ->
        :proc_lib.init_ack(answer)

      {answer, page} ->
        :proc_lib.init_ack(answer)
        :gen_server.enter_loop(__MODULE__, [hibernate_after: @idle], page)
    end
  end

  defp begin(module, context, work) do
    {:ok, page} = init({module, context})
    first(work, context, page)
  catch
    kind, reason -> {{:fault, kind, reason, __STACKTRACE__}, nil}
  end

  @impl GenServer
  def init({module, context}) do
    {:ok,
     %{
       name: nil,
       # The name is the one in the HTML.
       waiting: false,
       module: module,
       state: module.init(context),
       # The URL of the state.
       path: path(context.url),
       # The document and the page of the browser, with their version. After a new connection,
       # the two can be only versions. A new process has no version: each one is different.
       document: "",
       base: "",
       version: nil,
       channels: %{},
       # The promises in the state.
       promises: [],
       # The stream: the monitor of its request, and the call that waits for a text. It is
       # the end of the first HTML, or the stream of events.
       stream: nil,
       html: false,
       pull: nil,
       # With a stream, the time of the next ping. With none, the end of the process.
       timer: nil,
       # The browser did not get the events "page" and "url" of this stream.
       opened: false,
       url: nil,
       changed: false
     }}
  end

  defp first({:open, owner, version}, _context, page) do
    page = page |> join() |> put_name() |> connect(owner, version)
    {{self(), page.stream}, page}
  end

  defp first({:html, owner, nil, keep}, _context, page), do: first_html(page, owner, keep)

  defp first({:html, owner, fields, keep}, context, page) do
    {_status, state} = submit(page.module, fields, page.state)
    page = %{page | state: state}

    # The URL gives this state again: after a redirect, a reload does not send the form. Two
    # promises are the same here: the redirect gets its values.
    if no_promises(page.state) == no_promises(page.module.init(context)),
      do: {:redirect, nil},
      else: first_html(page, owner, keep)
  end

  defp first_html(page, _owner, :no) do
    {html, _page} = make_html(page)
    {{:html, html}, nil}
  end

  # No process can wait for the browser: the HTML gets all the values.
  defp first_html(page, owner, :all) do
    state = Enum.reduce(promises(page.state), page.state, &put_value(&2, &1, Web.await(&1)))
    first_html(%{page | state: state}, owner, :no)
  end

  defp first_html(page, owner, :yes) do
    :ok = :pg.join(__MODULE__, :waiting, self())
    {html, page} = page |> join() |> put_name() |> make_html()
    page = %{page | waiting: true}

    if page.promises == [] do
      {{:html, html}, start_timer(page, @wait)}
    else
      page = %{page | stream: Process.monitor(owner), html: true, opened: true}
      {{:html, html, {self(), page.stream}}, start_timer(page, @timeout)}
    end
  end

  defp make_html(page) do
    document = Live.document(page.module, page.state)
    base = Live.page(page.module, page.state)
    page = %{page | document: document, base: base, version: Changes.version(base, document)}
    script = if page.promises == [], do: Live.script_tag(:end), else: ""
    {Live.html(document, base, id(page), script), page}
  end

  @impl GenServer
  def handle_call({:connect, owner, version}, _from, page) do
    # The first version of the browser can be one from before a part of the HTML that is on its
    # way. The script waits for that part.
    version = if page.waiting, do: page.version, else: version
    page = page |> end_stream() |> put_new_name() |> connect(owner, version)
    {:reply, {self(), page.stream}, page}
  end

  def handle_call({:pull, stream}, from, %{stream: stream} = page),
    do: {:noreply, send_change(%{page | pull: from})}

  # A different stream replaced this one.
  def handle_call({:pull, _old}, _from, page), do: {:reply, :end, page}

  def handle_call({:submit, fields}, _from, page) do
    {status, state} = submit(page.module, fields, page.state)
    page = join(%{page | state: state, changed: true})
    {:reply, status, send_change(page)}
  end

  def handle_call({:show, module, context}, _from, page) do
    state = module.init(context)

    if Changes.same_document?(page.document, Live.document(module, state)) do
      path = path(context.url)
      page = %{page | module: module, state: state, path: path, url: path, changed: true}
      {:reply, 204, page |> join() |> send_change()}
    else
      {:reply, 205, page}
    end
  end

  def handle_call(:close, _from, page), do: {:stop, :normal, 204, page}

  @impl GenServer
  def handle_cast({:end, stream}, %{stream: stream} = page),
    do: {:noreply, page |> end_stream() |> start_timer(@wait)}

  # The end of a stream before the current one.
  def handle_cast({:end, _old}, page), do: {:noreply, page}

  def handle_cast({:message, name, channel, data}, page) do
    # A message of a channel that the page left does not go to the new page.
    case page.channels do
      %{^name => %{id: ^channel}} ->
        page = join(%{page | state: message(page.module, data, page.state), changed: true})
        {:noreply, send_change(page)}

      %{} ->
        {:noreply, page}
    end
  end

  # A promise of a state before this one does nothing.
  def handle_cast({:ended, promise, outcome}, page) do
    if promise in page.promises do
      state = put_value(page.state, promise, value(promise, outcome))
      {:noreply, send_change(join(%{page | state: state, changed: true}))}
    else
      {:noreply, page}
    end
  end

  # The request of the stream went away.
  @impl GenServer
  def handle_info({:DOWN, stream, :process, _owner, _reason}, %{stream: stream} = page),
    do: {:noreply, page |> end_stream() |> start_timer(@wait)}

  def handle_info({:timeout, timer, _page}, %{timer: timer, stream: nil} = page),
    do: {:stop, :normal, page}

  # The values of the first HTML need too much time: they come with the stream of events.
  def handle_info({:timeout, timer, _page}, %{timer: timer, html: true} = page),
    do: {:noreply, page |> end_stream() |> start_timer(@wait)}

  def handle_info({:timeout, timer, _page}, %{timer: timer} = page) do
    page = if page.pull, do: reply(page, {": ping\n\n", "", ""}), else: page
    {:noreply, page |> pack() |> start_timer(@ping)}
  end

  # A timer before the current one, or a message to a callback that does not wait for it now.
  def handle_info(_message, page), do: {:noreply, page}

  # The first name is in the HTML, and then in a URL, thus it can be in a log. It is for one
  # stream: a second tab with the same HTML gets its own process.
  defp put_new_name(%{waiting: true} = page) do
    for name <- [:waiting, page.name], do: :ok = :pg.leave(__MODULE__, name, self())
    put_name(%{page | waiting: false})
  end

  defp put_new_name(page), do: page

  defp put_name(page) do
    name = Web.Crypto.random_uuid()
    :ok = :pg.join(__MODULE__, name, self())
    %{page | name: name}
  end

  defp connect(page, owner, version) do
    page = %{page | stream: Process.monitor(owner), opened: false, url: page.path}
    page = start_timer(page, @ping)

    # The browser did not get the last change, or a different process made its page.
    if version == page.version do
      page
    else
      {base, document} = Changes.versions(version)
      %{page | base: base, document: document, version: version, changed: true}
    end
  end

  defp end_stream(%{stream: nil} = page), do: page

  defp end_stream(page) do
    Process.demonitor(page.stream)
    page = if page.pull, do: reply(page, :end), else: page
    %{page | stream: nil, html: false}
  end

  defp start_timer(page, time), do: %{page | timer: :erlang.start_timer(time, self(), :page)}

  # The status 205 is "Reset Content". With no script, the new page has an empty form.
  defp submit(module, fields, state) do
    case module.submit(fields, state) do
      {:reset, state} -> {205, state}
      state -> {204, state}
    end
  end

  defp message(module, data, state) do
    if function_exported?(module, :message, 2), do: module.message(data, state), else: state
  end

  # Joins the channels of the state, and leaves the others. The next step reads the data:
  # no message between the two is lost. Waits for the new promises of the state.
  defp join(page) do
    promises = promises(page.state)
    for promise <- promises, promise not in page.promises, do: follow(promise)
    names = if function_exported?(page.module, :channels, 1), do: page.module.channels(page.state)
    {stay, leave} = Map.split(page.channels, names || [])
    for {_name, %{channel: channel}} <- leave, do: BroadcastChannel.close(channel)

    channels =
      for name <- names || [], not is_map_key(stay, name), into: stay do
        {process, id} = {self(), make_ref()}
        channel = BroadcastChannel.new(name)
        tell = &GenServer.cast(process, {:message, name, id, &1.data})
        BroadcastChannel.onmessage(channel, tell)
        {name, %{channel: channel, id: id}}
      end

    %{page | channels: channels, promises: promises}
  end

  defp follow(promise) do
    process = self()
    tell = fn outcome -> &GenServer.cast(process, {:ended, promise, {outcome, &1}}) end
    Promise.then(promise, tell.(:fulfilled), tell.(:rejected))
  end

  # A rejection with no `catch` is a fault of the page, as an exception in a callback. It has
  # the place of the fault.
  defp value(_promise, {:fulfilled, value}), do: value

  defp value(promise, {:rejected, _reason}) do
    Web.await(promise)
  catch
    :exit, reason -> :erlang.raise(:error, reason, __STACKTRACE__)
  end

  defp promises(%Promise{} = promise), do: [promise]

  defp promises(%{} = state),
    do: for({_key, %Promise{} = promise} <- Map.to_list(state), do: promise)

  defp promises(_state), do: []

  defp no_promises(state), do: Enum.reduce(promises(state), state, &put_value(&2, &1, Promise))

  defp put_value(promise, promise, value), do: value

  defp put_value(state, promise, value),
    do: Map.merge(state, for({key, ^promise} <- Map.to_list(state), into: %{}, do: {key, value}))

  defp send_change(%{pull: nil} = page), do: page

  # The HTML ends after its last value. Each part has the version of the page after it.
  defp send_change(%{html: true} = page) do
    case change(page) do
      {_current, "", %{promises: []} = page} -> page |> end_stream() |> start_timer(@wait)
      {_current, "", page} -> page
      {_current, html, page} -> reply(page, {"", [html, Live.mark(id(page))], ""})
    end
  end

  defp send_change(page) do
    shown = id(page)
    {current, html, page} = change(page)
    first = if page.opened, do: [], else: first_event(shown, current)
    # The change comes before the URL: the browser then shows the page of the URL.
    url = if page.url, do: ["event: url\ndata: ", page.url, "\n\n"], else: []

    event =
      if html == "",
        do: {IO.iodata_to_binary([first, url]), "", ""},
        else: {[first, "id: ", id(page), "\n"], data(html), ["\n", url]}

    if event == {"", "", ""}, do: page, else: reply(%{page | opened: true, url: nil}, event)
  end

  # The browsers of a server that starts again do not all come back at the same time.
  defp first_event(id, version),
    do: ["retry: #{Enum.random(500..1_500)}\nid: ", id, "\nevent: page\ndata: ", version, "\n\n"]

  # The version of the page now, and the event that changes the page of the browser. Only the
  # first event of a stream needs that version.
  defp change(%{changed: false} = page), do: {page.version, "", page}

  defp change(page) do
    page = unpack(page)
    document = Live.document(page.module, page.state, page.document)
    new = Live.page(page.module, page.state, page.base)
    {document_html, shown} = Changes.document_changes(page.document, document)

    html =
      if is_binary(page.base),
        do: Changes.changes_since(page.base, new),
        else: Changes.changes(page.base, new)

    current = if not page.opened, do: Changes.version(new, document)
    page = %{page | document: shown, base: new, changed: false}

    case IO.iodata_to_binary([document_html, html]) do
      "" -> {current, "", page}
      html -> {current, html, %{page | version: Changes.version(new, shown)}}
    end
  end

  # The parts of a long list are large. While the page waits, they are compressed: 30 KB for
  # 1,000 rows, and not 380 KB.
  defp pack(%{base: [_ | _] = parts} = page) do
    if :erlang.external_size(parts) > @large,
      do: %{page | base: {:packed, parts |> :erlang.term_to_binary() |> zstd(:compress)}},
      else: page
  end

  defp pack(page), do: page

  defp unpack(%{base: {:packed, data}} = page),
    do: %{page | base: data |> zstd(:decompress) |> :erlang.binary_to_term()}

  defp unpack(page), do: page

  defp zstd(data, function), do: IO.iodata_to_binary(apply(:zstd, function, [data]))

  defp id(page), do: "#{page.name}/#{page.version}"

  defp data(text),
    do: IO.iodata_to_binary(for line <- lines(text), do: ["data: ", line, "\n"])

  defp lines(text), do: String.split(text, ["\r\n", "\n", "\r"])

  defp reply(page, event) do
    GenServer.reply(page.pull, event)
    %{page | pull: nil}
  end

  defp path(url), do: URL.pathname(url) <> URL.search(url)
end
