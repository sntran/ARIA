defmodule ARIA.Live.Page do
  @moduledoc false
  # The process of one open page, with its state and the page that the browser shows. Each
  # form, command, link, and message of a channel comes to it: thus they change the state
  # one after the other. The specification is `tla/LivePage.tla`.
  #
  # The process sends a change only when the stream asks for it. A browser that reads
  # slowly gets one change for many events, and no queue grows.
  use GenServer

  alias ARIA.Live
  alias ARIA.Live.Changes
  alias Web.BroadcastChannel
  alias Web.ReadableStream
  alias Web.ReadableStreamDefaultController
  alias Web.Response
  alias Web.TypeError
  alias Web.URL

  # A comment finds a page that went away with no message, and tells a proxy that the
  # connection is in use. The HTML Standard recommends one each 15 seconds.
  @ping 15_000

  # The time that a request waits for the work of the process.
  @timeout 30_000

  @doc """
  The response with the events of a page. `versions` are the versions of the page and of the
  document that the browser has.
  """
  def open(module, context, versions) do
    name = Web.Crypto.random_uuid()

    {:ok, page} = GenServer.start(__MODULE__, {name, self(), module, context, versions})

    source = %{
      start: fn controller -> GenServer.cast(page, {:start, controller}) end,
      pull: fn _controller -> GenServer.cast(page, :pull) end,
      cancel: fn _reason -> GenServer.cast(page, :stop) end
    }

    Response.new(ReadableStream.new(source, high_water_mark: 0),
      headers: %{"content-type" => "text/event-stream", "cache-control" => "no-store"}
    )
  end

  @doc """
  Gives the fields of a form to the page with this name. The result is a status: 204, or
  410 for a page with no process.
  """
  def submit(name, fields), do: call(name, {:submit, fields})

  @doc """
  Shows a different URL in the page with this name. The status is 205 when the new page
  has a different document: the browser then loads it.
  """
  def show(name, module, context), do: call(name, {:show, module, context})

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

  @impl GenServer
  def init({name, owner, module, context, {version, document}}) do
    Process.monitor(owner)
    Process.send_after(self(), :ping, @ping)
    :ok = :pg.join(__MODULE__, name, self())

    page =
      join(%{
        name: name,
        module: module,
        state: module.init(context),
        # The document and the page of the browser: first their versions, and then the ones
        # that the process sent.
        document: document,
        base: version,
        channels: %{},
        controller: nil,
        opened: false,
        changed: true,
        asked: false,
        url: path(context.url)
      })

    {:ok, page}
  end

  @impl GenServer
  def handle_call({:submit, fields}, _from, page) do
    page = join(%{page | state: page.module.submit(fields, page.state), changed: true})
    {:reply, 204, send_change(page)}
  end

  def handle_call({:show, module, context}, _from, page) do
    state = module.init(context)
    {document, _page} = Live.document(module, state)

    if Changes.same_document?(page.document, document) do
      page = %{page | module: module, state: state, url: path(context.url), changed: true}
      {:reply, 204, page |> join() |> send_change()}
    else
      {:reply, 205, page}
    end
  end

  @impl GenServer
  def handle_cast({:start, controller}, page),
    do: {:noreply, send_change(%{page | controller: controller})}

  def handle_cast(:pull, page), do: {:noreply, send_change(%{page | asked: true})}
  def handle_cast(:stop, page), do: {:stop, :normal, page}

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

  @impl GenServer
  def handle_info(:ping, page) do
    Process.send_after(self(), :ping, @ping)
    {:noreply, if(page.asked, do: enqueue(page, ": ping\n\n"), else: page)}
  end

  def handle_info({:DOWN, _monitor, :process, _owner, _reason}, page), do: {:stop, :normal, page}

  # A fault in the module ends the stream: the browser then connects again, and gets
  # the page of its URL.
  @impl GenServer
  def terminate(_reason, %{controller: nil}), do: :ok

  def terminate(_reason, page) do
    ReadableStreamDefaultController.close(page.controller)
  rescue
    # The stream ended before the process.
    TypeError -> :ok
  end

  defp message(module, data, state) do
    if function_exported?(module, :message, 2), do: module.message(data, state), else: state
  end

  # Joins the channels of the state, and leaves the others. The next step reads the data:
  # no message between the two is lost.
  defp join(page) do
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

    %{page | channels: channels}
  end

  defp send_change(%{asked: true, changed: true, controller: %{}} = page) do
    {document, new} = Live.document(page.module, page.state)
    {document_html, shown} = Changes.document_changes(page.document, document)

    html =
      if is_binary(page.base),
        do: Changes.changes_since(page.base, new),
        else: Changes.changes(page.base, new)

    html = [document_html, html]

    # The change comes before the URL: the browser then shows the page of the URL.
    events = [
      if(not page.opened, do: event("page", [page.name, " ", Changes.version(new, document)])),
      if(IO.iodata_length(html) > 0, do: change(Changes.version(new, shown), html)),
      if(page.url, do: event("url", page.url))
    ]

    page = %{page | document: shown, base: new, url: nil, opened: true, changed: false}
    text = events |> Enum.reject(&is_nil/1) |> IO.iodata_to_binary()
    if text == "", do: page, else: enqueue(page, text)
  end

  defp send_change(page), do: page

  defp change(version, html),
    do: ["id: ", version, "\n", data(IO.iodata_to_binary(html)), "\n"]

  defp event(type, data), do: ["event: ", type, "\n", "data: ", data, "\n\n"]

  defp data(text),
    do: for(line <- String.split(text, ["\r\n", "\n", "\r"]), do: ["data: ", line, "\n"])

  defp enqueue(page, text) do
    page = %{page | asked: false}
    ReadableStreamDefaultController.enqueue(page.controller, text)
    page
  rescue
    # The browser went away at the same time: the stream then stops this process.
    TypeError -> page
  end

  defp path(url), do: URL.pathname(url) <> URL.search(url)
end
