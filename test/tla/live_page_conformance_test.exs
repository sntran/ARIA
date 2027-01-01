defmodule ARIA.TLA.LivePageConformanceTest do
  # Compares a real page with the specification `tla/LivePage.tla`.
  #
  # The test is the browser. It makes a random list of commands, does each command on the
  # real process and on the specification, and compares the two states and the page of the
  # browser. The test reads the stream only for the command `:read`: a list with few reads
  # is a slow browser.
  use ExUnit.Case, async: false
  use ExUnitProperties

  import ARIA.Test.Poll
  import ExUnit.CaptureLog

  alias ARIA.Live
  alias ARIA.Live.Page
  alias ARIA.Test.Counter
  alias ARIA.Test.Patch
  alias ARIA.Test.SpecModel
  alias Web.ReadableStream
  alias Web.ReadableStreamDefaultReader
  alias Web.Request
  alias Web.Response

  @limits [
    {"MaxWrites = 1", "MaxWrites = 40"},
    {"MaxClicks = 1", "MaxClicks = 40"},
    {"MaxUrl = 1", "MaxUrl = 40"},
    {"MaxStops = 1", "MaxStops = 40"}
  ]

  setup do
    start_supervised!({Counter, "conformance"})
    :ok
  end

  defp command do
    frequency([
      {6, constant(:read)},
      {6, constant(:connect)},
      {3, constant(:write)},
      {3, constant(:click)},
      {3, constant(:visit)},
      {1, constant(:ping)},
      {2, member_of([:lose, :lose_with_no_signal])},
      {1, constant(:old_signals)},
      {1, constant(:timeout)},
      {1, member_of([:fault_before, :fault_after])}
    ])
  end

  @tag timeout: 120_000
  property "a page does each command as the specification permits" do
    check all(commands <- list_of(command(), max_length: 16), max_runs: 300) do
      # After a failure, a process of that run gets no message of the next run.
      Counter.reset("conformance-#{System.unique_integer()}")

      capture_log(fn ->
        run = load(%{model: SpecModel.start("LivePage", @limits), messages: 0, url: 0})
        run = Enum.reduce(commands, compare(run), &compare(command(&1, &2)))
        run = Enum.reduce([:connect, :read, :read], run, &compare(command(&1, &2)))
        assert run.html == page(run.url, Counter.data())
        leave(run)
      end)
    end
  end

  # The commands

  defp command(:write, run) do
    Counter.write()
    run |> message() |> actions(["Write"])
  end

  # With no process, the request did nothing, and goes again as with no script.
  defp command(:click, %{page: nil} = run) do
    assert submit(run, "").status == 410
    assert submit(%{run | id: "/"}, "").status == 303
    actions(run, ["Click", "Send", "AnswerClick"])
  end

  defp command(:click, run) do
    assert submit(run, "").status == 204
    run |> message() |> actions(["Click", "Send"]) |> actions(["HandleClick", "AnswerClick"])
  end

  defp command(:visit, run) do
    run = %{run | url: run.url + 1}
    status = fetch("http://localhost/", "#{run.url}", headers: aria_live(run)).status
    run = actions(run, ["Visit", "Send"])

    if run.page do
      assert status == 204
      actions(run, ["HandleShow", "AnswerShow"])
    else
      assert status == 410
      run |> actions(["Load"]) |> load()
    end
  end

  # A ping changes nothing in the page, and goes only to a browser that waits. With no stream,
  # the same timer ends the process: the command `:timeout` does it.
  defp command(:ping, run) do
    stream = run.page != nil and SpecModel.get(run.model, "has")
    if stream, do: send(run.page, {:timeout, :sys.get_state(run.page).timer, :page})

    cond do
      not stream ->
        run

      run.waits ->
        %{reader: reader} = run
        assert_receive {:chunk, ^reader, ": ping\n\n"}
        read(run)

      SpecModel.enabled?(run.model, "Ping") ->
        actions(run, ["Ping"])

      true ->
        run
    end
  end

  # The stream asks for a chunk only when the browser took the last one.
  defp command(:read, %{reader: nil} = run), do: run
  defp command(:read, %{waits: true} = run), do: run
  defp command(:read, run), do: run |> read() |> actions(["Ask"])

  defp command(:connect, %{reader: nil} = run), do: connect(run)
  defp command(:connect, run), do: run

  # The process gets the end of the stream, or it does not know that the browser went away.
  defp command(:lose, %{reader: reader} = run) when reader != nil do
    Web.await(ReadableStreamDefaultReader.cancel(reader))
    run |> disconnect() |> actions(["LoseStream", "StreamEnd"])
  end

  defp command(:lose_with_no_signal, %{reader: reader} = run) when reader != nil,
    do: run |> disconnect() |> actions(["LoseStream"])

  # The signals of a stream before the current one.
  defp command(:old_signals, %{page: page} = run) when page != nil do
    assert GenServer.call(page, {:pull, make_ref()}) == :end
    GenServer.cast(page, {:end, make_ref()})
    send(page, {:timeout, make_ref(), :page})
    send(page, {:DOWN, make_ref(), :process, self(), :normal})
    run
  end

  defp command(:timeout, %{page: page} = run) when page != nil do
    if SpecModel.enabled?(run.model, "Timeout") do
      monitor = Process.monitor(page)
      send(page, {:timeout, :sys.get_state(page).timer, :page})
      assert_receive {:DOWN, ^monitor, :process, _page, :normal}
      actions(%{run | page: nil}, ["Timeout"])
    else
      run
    end
  end

  defp command(fault, %{page: page} = run)
       when page != nil and fault in [:fault_before, :fault_after] do
    [time, action] =
      if fault == :fault_before, do: ["before", "FaultBefore"], else: ["after", "FaultAfter"]

    monitor = Process.monitor(page)
    assert {{%RuntimeError{}, _stack}, _call} = catch_exit(submit(run, time))
    assert_receive {:DOWN, ^monitor, :process, _page, {%RuntimeError{}, _stack}}

    %{run | page: nil}
    |> disconnect()
    |> actions(["Click", "Send"])
    |> actions([action, "AnswerClick"])
  end

  defp command(_none, run), do: run

  defp disconnect(run), do: %{run | reader: nil, waits: false}

  # Only a process that runs gets the message.
  defp message(%{page: nil} = run), do: run
  defp message(run), do: %{run | messages: run.messages + 1}

  # The specification. Between two actions, the process does the work that it can do: it
  # sends a change, or takes a message of its mailbox.
  defp actions(run, names), do: %{run | model: names |> Enum.reduce(run.model, &step/2) |> work()}

  defp step(name, model), do: SpecModel.step!(model, name)

  defp work(model),
    do: SpecModel.settle(model, [{"Flush", []}, {"HandleMessage", []}, {"OldEnd", []}])

  # The two states, and the page of the browser. The model has an empty mailbox: the real
  # page must have each message before the comparison.
  defp compare(run) do
    run = apply_change(run, SpecModel.get(run.model, "chunk"))
    model = SpecModel.to_map(run.model)

    until(fn -> Counter.messages() == run.messages end)
    assert Counter.data() == model["data"]
    assert {run.page != nil, run.reader != nil} == {model["proc"] == "run", model["conn"]}

    if run.page do
      until(fn ->
        page = :sys.get_state(run.page)

        {page.state, page.pull != nil, page.changed, page.stream != nil} ==
          {"#{model["at"]}", model["asked"], model["changed"], model["has"]}
      end)
    end

    [url, data] = model["shown"]
    assert run.html == page(url, data)
    if run.reader, do: assert(run.waits == model["asked"])
    run
  end

  defp apply_change(run, []), do: run

  defp apply_change(%{reader: reader} = run, [_patch]) do
    assert_receive {:chunk, ^reader, text}
    actions(show(%{run | waits: false}, text), ["Apply"])
  end

  # The real page

  defp page(url, data) do
    ~s(<head><?start name="document.1"><title>Page #{url}</title><?end></head><body><aria-live>) <>
      ~s(<?start name="page"><?start name="1">#{url}<?end> ) <>
      ~s(<?start name="2">#{data}<?end><?end></aria-live></body>)
  end

  # The first HTML. Its process waits for the stream.
  defp load(run) do
    html = "http://localhost/" |> fetch("#{run.url}") |> then(&Web.await(Response.text(&1)))
    [_, id] = Regex.run(~r/<aria-live page="(.*?)">/, html)
    html = Regex.replace(~r/<aria-live .*?>/, html, "<aria-live>")
    html = Regex.replace(~r/<script .*?<\/script>/, html, "")
    loaded = %{html: html, id: id, page: process(id), path: run.url, last: false, reader: nil}
    run |> Map.merge(loaded) |> Map.put(:waits, false)
  end

  defp process(id) do
    [page] = :pg.get_members(Page, name(id))
    page
  end

  defp name(id), do: id |> String.split("/") |> List.first()

  # After the first stream, the browser uses its first URL again, and sends the last
  # identifier. With no process, the script opens a stream with the current URL.
  defp connect(%{last: true} = run) do
    headers = %{"accept" => "text/event-stream", "last-event-id" => run.id}
    response = fetch("http://localhost/?aria-page=old/1", "#{run.path}", headers: headers)
    assert response.status == if(run.page, do: 200, else: 204)

    if run.page,
      do: connected(run, response, "Connect"),
      else: connect(%{run | last: false, path: run.url})
  end

  defp connect(run) do
    headers = %{"accept" => "text/event-stream"}
    response = fetch("http://localhost/?aria-page=#{run.id}", "#{run.url}", headers: headers)
    connected(run, response, if(run.page, do: "Connect", else: "New"))
  end

  # The first chunk has the name of the page, also when the page of the browser is current.
  # The test reads it, and asks for the next one.
  defp connected(run, response, action) do
    shown = run.id |> String.split("/") |> List.last()
    run = read(%{run | reader: ReadableStream.get_reader(response.body), last: true})
    %{reader: reader} = run
    assert_receive {:chunk, ^reader, text}
    [_, id] = Regex.run(~r/^retry: \d+\nid: (\S+)\nevent: page\ndata: [\d.]+\n\n/, text)
    assert String.ends_with?(id, "/" <> shown)
    page = process(id)
    assert run.page in [nil, page]

    run = %{run | id: id, page: page} |> actions([action]) |> actions(["Ask"])
    same = SpecModel.get(run.model, "chunk") == []
    assert same == not (text =~ "<template")
    run = show(run, text)
    if same, do: read(run), else: run |> actions(["Apply"]) |> read() |> actions(["Ask"])
  end

  defp read(%{reader: reader} = run) do
    test = self()

    reader
    |> ReadableStreamDefaultReader.read()
    |> Web.Promise.then(&if not &1.done, do: send(test, {:chunk, reader, &1.value}))

    %{run | waits: true}
  end

  # The browser of the test shows the changes of a chunk.
  defp show(run, text) do
    for event <- String.split(text, "\n\n", trim: true),
        not (event =~ "event: "),
        reduce: run do
      run ->
        [_, id] = Regex.run(~r/^id: (.*)$/m, event)
        data = for "data: " <> line <- String.split(event, "\n"), do: line
        %{run | id: id, html: Patch.apply(run.html, Enum.join(data, "\n"))}
    end
  end

  # The browser closes the page: its process stops at once.
  defp leave(run) do
    monitor = Process.monitor(run.page)

    assert fetch("http://localhost/?aria-closed=#{name(run.id)}", "0").status == 204

    assert_receive {:DOWN, ^monitor, :process, _page, :normal}
    run = actions(run, ["Leave", "HandleClose"])
    assert {SpecModel.get(run.model, "proc"), SpecModel.get(run.model, "left")} == {"none", true}
  end

  defp aria_live(%{id: "/"}), do: %{}
  defp aria_live(run), do: %{"aria-live" => name(run.id)}

  defp submit(run, fault) do
    headers = %{"content-type" => "application/x-www-form-urlencoded"}

    fetch("http://localhost/", "#{run.url}",
      method: "POST",
      headers: Map.merge(headers, aria_live(run)),
      body: "click=#{fault}"
    )
  end

  defp fetch(url, param, init \\ []),
    do: Live.fetch(Counter, Request.new(url, init), %{"url" => param})
end
