defmodule ARIA.Test.Tab do
  @moduledoc false
  # A tab of a small browser, for the tests of a page. It sends the same requests as a browser
  # with the script `live.js`, or with no script. Each request calls the plug in its own
  # process, with the process of the test in its callers.
  use GenServer, restart: :temporary

  import ARIA.HTML, only: [get: 2]

  alias ARIA.Accessibility
  alias ARIA.HTML
  alias ARIA.Live.Page
  alias ARIA.Test.Adapter
  alias ARIA.Test.Document
  alias ARIA.Test.Validity
  alias Web.FormData
  alias Web.Headers
  alias Web.URL
  alias Web.URLSearchParams

  @origin "http://www.example.com"

  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @doc """
  Does one action. The result is `{:ok, value}`, `{:error, text}`, or `{:fault, kind, reason,
  stack}` for a fault in the code of the user.
  """
  def run(tab, action), do: GenServer.call(tab, action, :infinity)

  @doc """
  Waits for the next change of the page after the one with the number `count`. The result is as
  for `run/2`, or `:timeout`.
  """
  def next(tab, count, time) do
    ref = make_ref()
    send(tab, {:next, self(), ref, count})

    receive do
      {^ref, answer} -> answer
    after
      max(time, 0) -> :timeout
    end
  end

  @impl GenServer
  def init(options) do
    Process.flag(:trap_exit, true)
    Process.put(:"$callers", options[:callers])

    {:ok,
     %{
       plug: options[:plug],
       conn: options[:conn],
       script: options[:script],
       check: options[:check],
       # A page that does not become idle in this time has a fault.
       timeout: 30_000,
       cookies: %{},
       url: nil,
       status: nil,
       document: %Document{},
       # The name and the version of the page, its process, and the stream of its events.
       id: nil,
       page: nil,
       stream: nil,
       events: "",
       # The processes of the pages that the requests of this tab started, with their monitors.
       pages: [],
       # The number of the messages from the page, and the process that waits for the next one.
       count: 0,
       waits: nil,
       # A fault of the page, or a failure between two actions.
       failed: nil
     }}
  end

  @impl GenServer
  def handle_call(_action, _from, %{failed: failed} = tab) when failed != nil,
    do: {:reply, failed, tab}

  def handle_call(action, _from, tab) do
    {answer, tab} = act(action, tab)
    {:reply, check(tab) || {:ok, answer}, tab}
  catch
    {:error, text} -> {:reply, {:error, text}, tab}
    fault -> {:reply, fault, %{tab | failed: fault}}
  end

  @impl GenServer
  def handle_info({:next, process, ref, count}, tab) do
    tab = %{tab | waits: {process, ref}}
    {:noreply, if(tab.failed != nil or tab.count != count, do: answer(tab), else: tab)}
  end

  def handle_info(message, tab) do
    tab = event(tab, message)
    {:noreply, answer(%{tab | count: tab.count + 1, failed: tab.failed || check(tab)})}
  catch
    failed -> {:noreply, answer(%{tab | failed: failed})}
  end

  defp answer(%{waits: nil} = tab), do: tab

  defp answer(%{waits: {process, ref}} = tab) do
    send(process, {ref, tab.failed || {:ok, nil}})
    %{tab | waits: nil}
  end

  # The pages stop before the end of the test: they can use its database connection.
  @impl GenServer
  def terminate(_reason, tab) do
    for {page, _monitor} <- find_pages(tab).pages do
      # The message of the first monitor can be one that this process read.
      monitor = Process.monitor(page)
      Process.exit(page, :kill)
      receive do: ({:DOWN, ^monitor, :process, _page, _reason} -> :ok)
    end
  end

  defp name(id), do: id |> String.split("/") |> List.first()

  # The actions of the user

  defp act({:open, path}, tab), do: {nil, load(tab, "GET", URL.new(path, @origin))}

  defp act(:read, tab) do
    tab = settle(tab)
    {%{page: tab.document.page, url: path(tab.url), status: tab.status, count: tab.count}, tab}
  end

  defp act({:click, at}, tab) do
    place = place(tab, at)
    {nil, tab |> step(place, Document.click(tab.document, place)) |> settle()}
  end

  defp act({:fill, at, value}, tab) do
    {field, _around} = place = place(tab, at)
    {nil, tab |> step(place, {:field, Document.fill(tab.document, field, value)}) |> settle()}
  end

  defp act({:enter, at}, tab) do
    place = place(tab, at)
    {nil, tab |> step(place, Document.enter(tab.document, place)) |> settle()}
  end

  # The element of this number: a change can come after the process of the test found it.
  defp place(tab, at) do
    Enum.find(tab.document.page.elements, fn {element, _around} -> element.at == at end) ||
      throw({:error, "A change of the server removed this element before the action."})
  end

  defp step(tab, _place, {:document, document}), do: %{tab | document: document}
  defp step(tab, _place, {:submit, form, button}), do: submit(tab, form, button)

  # A form with the method GET is a search: each change of a field sends it.
  defp step(tab, place, {:field, document}) do
    form = Document.form(document.page, place)
    tab = %{tab | document: document}

    if tab.stream != nil and form != nil and here?(tab, form, nil, "get"),
      do: visit(tab, URL.search(tab.url, query(tab, form, nil))),
      else: tab
  end

  defp step(%{stream: nil}, _place, {:command, name, _value}) do
    throw(
      {:error, "With no script, the command --#{name} does nothing. Use the button of a form."}
    )
  end

  defp step(tab, _place, {:command, name, value}),
    do: post(tab, URLSearchParams.new(%{name => value}), nil)

  defp step(tab, _place, {:link, href}) do
    url = URL.new(href, tab.url)

    cond do
      String.contains?(href, "#") and path(url) == path(tab.url) -> tab
      tab.stream != nil and URL.origin(url) == URL.origin(tab.url) -> visit(tab, url)
      true -> load(tab, "GET", url)
    end
  end

  defp submit(tab, form, button) do
    check_form(tab, form, button)
    url = URL.new(Document.attribute(form, button, "action") || "", tab.url)

    case String.downcase(Document.attribute(form, button, "method") || "get") do
      "post" -> send_form(tab, form, button, url)
      "dialog" -> %{tab | document: Document.close_dialog(tab.document, form)}
      _get when tab.stream != nil -> visit(tab, URL.search(url, query(tab, form, button)))
      _get -> load(tab, "GET", URL.search(url, query(tab, form, button)))
    end
  end

  defp check_form(tab, form, button) do
    checks? =
      get(form, "novalidate") == nil and (button == nil or get(button, "formnovalidate") == nil)

    faults = if checks?, do: Validity.faults(tab.document.page, form), else: []

    if faults != [] do
      fields = Enum.map_join(faults, "\n", fn {name, fault} -> ~s(  "#{name}": #{fault}) end)

      throw(
        {:error, "The browser does not send the form. These fields are not correct:\n\n#{fields}"}
      )
    end
  end

  defp send_form(tab, form, button, url) do
    entries = Document.entries(tab.document.page, form, button)
    files? = Enum.any?(entries, fn {_name, value} -> not is_binary(value) end)
    multipart? = Document.attribute(form, button, "enctype") == "multipart/form-data"
    here? = tab.stream != nil and here?(tab, form, button, "post")
    body = if multipart? or (files? and here?), do: form_data(entries), else: params(entries)
    if here?, do: post(tab, body, form), else: load(tab, "POST", url, body)
  end

  defp form_data(entries) do
    Enum.reduce(entries, FormData.new(), fn {name, value}, form ->
      FormData.append(form, name, value)
    end)
  end

  # A form with no `enctype="multipart/form-data"` has only the names of the files.
  defp params(entries) do
    Enum.reduce(entries, URLSearchParams.new(), fn {name, value}, params ->
      URLSearchParams.append(params, name, if(is_binary(value), do: value, else: value.name))
    end)
  end

  defp query(tab, form, button),
    do: "?" <> to_string(tab.document.page |> Document.entries(form, button) |> params())

  # Tells if a form has this method and the URL of the page: see `live.js`.
  defp here?(tab, form, button, method) do
    to = URL.new(Document.attribute(form, button, "action") || "", tab.url)

    String.downcase(Document.attribute(form, button, "method") || "get") == method and
      URL.origin(to) == URL.origin(tab.url) and URL.pathname(to) == URL.pathname(tab.url) and
      URL.search(to) in ["", URL.search(tab.url)]
  end

  # The requests of the script

  defp post(tab, body, form) do
    {status, _headers, _ref, tab} =
      request(tab, "POST", tab.url, %{"aria-live" => name(tab.id)}, body)

    cond do
      status == 205 and form != nil -> %{tab | document: Document.reset(tab.document, form)}
      status in [204, 205] -> tab
      true -> throw({:error, "The server answered the form with the status #{status}."})
    end
  end

  # The page on the server goes to a different URL. The fields of a search have its values.
  defp visit(tab, url) do
    case request(tab, "GET", url, %{"aria-live" => name(tab.id)}) do
      {204, _headers, _ref, tab} ->
        tab = settle(%{tab | url: url})

        for {%{tag: "form"} = form, _around} <- tab.document.page.elements,
            here?(tab, form, nil, "get"),
            reduce: tab do
          tab -> %{tab | document: Document.search(tab.document, form, URL.search_params(url))}
        end

      {_status, _headers, _ref, tab} ->
        load(tab, "GET", url)
    end
  end

  # The requests of a browser with no script

  defp load(tab, method, url, body \\ nil, redirects \\ 0) do
    if URL.origin(url) != @origin,
      do: throw({:error, "The browser goes to a different site: #{URL.href(url)}"})

    {status, headers, ref, tab} =
      request(close(tab), method, url, %{"accept" => "text/html"}, body)

    location = Headers.get(headers, "location")
    tab = %{tab | url: url, status: status}

    cond do
      location == nil or status not in [301, 302, 303, 307, 308] -> read(tab, ref)
      redirects == 20 -> throw({:error, "The URL #{path(url)} has more than 20 redirects."})
      status in [307, 308] -> load(tab, method, URL.new(location, url), body, redirects + 1)
      true -> load(tab, "GET", URL.new(location, url), nil, redirects + 1)
    end
  end

  # The script opens the stream of events as soon as its tag is in the HTML. The HTML with late
  # values then ends.
  defp read(tab, ref, html \\ "") do
    script? = tab.script and tab.stream == nil and html =~ ~s(src="?aria-script=)
    tab = if script?, do: connect(tab, last_id(html)), else: tab

    receive do
      {^ref, :chunk, text} -> read(tab, ref, html <> text)
      {^ref, :end} -> settle(%{ended(tab) | document: Document.new(html)})
      {^ref, :fault, kind, reason, stack} -> throw({:fault, kind, reason, stack})
    end
  end

  defp last_id(html) do
    [_all, id] = ~r/<aria-live page="([^"]*)">/ |> Regex.scan(html) |> List.last()
    id
  end

  # A page can stop before its first event. Then the script connects again, as in a browser.
  defp connect(tab, id, times \\ 10) do
    search = URL.search(tab.url)
    search = search <> if(search == "", do: "?", else: "&") <> "aria-page=" <> id
    url = URL.search(tab.url, search)
    {status, _headers, ref, tab} = request(tab, "GET", url, %{"accept" => "text/event-stream"})

    if status != 200 do
      throw(
        {:error,
         """
         The stream of the page got the status #{status}. The router must give the page also the \
         requests with the header "accept: text/event-stream".\
         """}
      )
    end

    receive do
      {^ref, :chunk, text} -> first_event(%{tab | stream: ref}, text)
      {^ref, :end} when times > 0 -> tab |> ended() |> connect(id, times - 1)
      {^ref, :end} -> throw({:error, "The page stops before its first event."})
    end
  end

  # The process of the page is known with its name of the first event.
  defp first_event(tab, text) do
    [_all, id, later] = Regex.run(~r/^.*?\nid: (\S+)\nevent: page\n.*?\n\n(.*)$/s, text)
    [page] = :pg.get_members(Page, name(id))
    event(%{tab | id: id, page: page}, {tab.stream, :chunk, later})
  end

  # The browser goes to a different document.
  defp close(%{stream: nil} = tab), do: tab

  defp close(tab) do
    url = URL.search(tab.url, "?aria-closed=" <> name(tab.id))
    {_status, _headers, _ref, tab} = request(tab, "GET", url, %{})
    ended(%{tab | stream: nil, page: nil, events: ""})
  end

  defp path(url), do: URL.pathname(url) <> URL.search(url)

  defp request(tab, method, url, headers, body \\ nil) do
    {status, headers, ref, tab} = Adapter.request(tab, method, url, headers, body)
    {status, headers, ref, if(tab.stream, do: tab, else: find_pages(tab))}
  end

  # The process of a page has this process in its callers.
  defp find_pages(tab) do
    pages =
      for name <- :pg.which_groups(Page),
          page <- :pg.get_members(Page, name),
          not List.keymember?(tab.pages, page, 0),
          {_key, [_ | _] = callers} <- [Process.info(page, {:dictionary, :"$callers"})],
          self() in callers,
          uniq: true,
          do: page

    %{tab | pages: for(page <- pages, do: {page, Process.monitor(page)}) ++ tab.pages}
  end

  # A response ended. When its page stopped, the message of the monitor tells the reason.
  defp ended(tab) do
    case Enum.find(tab.pages, fn {page, _monitor} -> not Process.alive?(page) end) do
      nil ->
        tab

      {_page, monitor} ->
        receive do
          {:DOWN, ^monitor, :process, _page, _reason} = message ->
            tab |> event(message) |> ended()
        end
    end
  end

  # The events of the page

  # Waits until the page has no more work, and until the tab has all its changes.
  defp settle(tab), do: settle(tab, System.monotonic_time(:millisecond) + tab.timeout)

  defp settle(%{stream: nil} = tab, _last), do: tab

  defp settle(%{stream: ref} = tab, last) do
    idle? = idle?(tab)

    receive do
      message when elem(message, 0) in [ref, :DOWN] -> tab |> event(message) |> settle(last)
    after
      0 ->
        cond do
          idle? -> tab
          System.monotonic_time(:millisecond) < last -> settle(tab, last)
          true -> throw({:error, "The page does not end its work."})
        end
    end
  end

  defp idle?(tab) do
    page = :sys.get_state(tab.page, tab.timeout)
    page.pull != nil and not page.changed and "#{page.name}/#{page.version}" == tab.id
  catch
    # The process stopped: its stream tells the reason.
    :exit, _reason -> false
  end

  defp event(%{stream: ref} = tab, {ref, :chunk, text}) do
    {events, [rest]} = Enum.split(String.split(tab.events <> text, "\n\n"), -1)
    Enum.reduce(events, %{tab | events: rest}, &apply_event(fields(&1), &2))
  end

  # The process of a page stopped: the browser closed it, or a callback has a fault.
  defp event(tab, {:DOWN, monitor, :process, _page, reason}) do
    if reason in [:normal, :noproc],
      do: %{tab | pages: List.keydelete(tab.pages, monitor, 1)},
      else: throw(Adapter.reason(reason))
  end

  # A request ended, or its process.
  defp event(tab, _message), do: tab

  defp fields(event) do
    for line <- String.split(event, "\n"),
        [name, value] <- [String.split(line, ": ", parts: 2)],
        reduce: %{} do
      fields -> Map.update(fields, name, value, &(&1 <> "\n" <> value))
    end
  end

  defp apply_event(%{"data" => _url, "event" => "url"}, tab), do: tab

  defp apply_event(%{"id" => id, "data" => html}, tab),
    do: %{tab | id: id, document: Document.change(tab.document, html)}

  # A ping.
  defp apply_event(_fields, tab), do: tab

  # The failure for a page that a person with a screen reader cannot use, or `nil`.
  defp check(%{check: false}), do: nil

  defp check(tab) do
    case tab.document.nodes
         |> HTML.flatten()
         |> Accessibility.faults()
         |> Enum.map(&elem(&1, 1)) do
      [] ->
        nil

      faults ->
        texts = faults |> Enum.uniq() |> Enum.map_join("\n", &("  * " <> &1))

        {:error,
         "A person with a screen reader cannot use the page #{path(tab.url)}:\n\n#{texts}"}
    end
  end
end
