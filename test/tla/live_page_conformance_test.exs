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
    {"MaxClicks = 2", "MaxClicks = 40"},
    {"MaxUrl = 2", "MaxUrl = 40"},
    {"MaxStops = 1", "MaxStops = 40"}
  ]

  setup do
    start_supervised!({Counter, "conformance"})
    :ok
  end

  defp command do
    frequency([
      {6, constant(:read)},
      {3, constant(:write)},
      {3, constant(:click)},
      {3, constant(:visit)},
      {1, constant(:ping)},
      {1, constant(:lose)},
      {1, constant(:click_with_no_process)},
      {1, member_of([:fault_before, :fault_after])}
    ])
  end

  @tag timeout: 120_000
  property "a page does each command as the specification permits" do
    check all(commands <- list_of(command(), max_length: 12), max_runs: 120) do
      capture_log(fn ->
        html = "http://localhost/" |> fetch("0") |> then(&Web.await(Response.text(&1)))
        [_, version] = Regex.run(~r/version="([\d.]*)"/, html)
        html = Regex.replace(~r/<aria-live .*?>/, html, "<aria-live>")
        html = Regex.replace(~r/<script .*?<\/script>/, html, "")

        run = %{
          model: SpecModel.start("LivePage", @limits),
          first: Counter.data(),
          messages: Counter.messages(),
          html: html,
          version: version,
          url: 0,
          waits: false
        }

        run =
          Enum.reduce(
            commands ++ [:read, :read],
            compare(connect(run)),
            &compare(command(&1, &2))
          )

        assert run.html == page(run.url, Counter.data())
        cancel(run)
      end)
    end
  end

  # The commands

  defp command(:write, run) do
    Counter.write()
    run |> message() |> actions(["Write"])
  end

  defp command(:click, run) do
    assert submit(run, "").status == 204
    run |> message() |> actions(["Click", "Send"]) |> actions(["HandleClick", "Answer"])
  end

  defp command(:visit, run) do
    run = %{run | url: run.url + 1}
    headers = %{"aria-live" => run.name}
    assert fetch("http://localhost/", "#{run.url}", headers: headers).status == 204
    run |> actions(["Visit", "Send"]) |> actions(["HandleShow", "Answer"])
  end

  # A ping changes nothing in the page, and goes only to a browser that waits.
  defp command(:ping, run) do
    send(run.page, :ping)
    if run.waits, do: assert_receive({:chunk, ": ping\n\n"})
    if run.waits, do: read(run), else: run
  end

  # The stream asks for a chunk only when the browser took the last one.
  defp command(:read, %{waits: true} = run), do: run
  defp command(:read, run), do: run |> read() |> actions(["Ask"])

  defp command(:lose, run), do: run |> lose() |> actions(["Lose"]) |> connect()

  # The request finds no process: it did nothing, and goes again as with no script.
  defp command(:click_with_no_process, run) do
    run = run |> lose() |> actions(["Lose"])
    assert submit(run, "").status == 410
    assert submit(%{run | name: nil}, "").status == 303
    run |> actions(["Click", "Send", "Answer"]) |> connect()
  end

  defp command(fault, run) do
    [time, action] =
      if fault == :fault_before, do: ["before", "FaultBefore"], else: ["after", "FaultAfter"]

    monitor = Process.monitor(run.page)
    assert {{%RuntimeError{}, _stack}, _call} = catch_exit(submit(run, time))
    assert_receive {:DOWN, ^monitor, :process, _page, {%RuntimeError{}, _stack}}
    run |> actions(["Click", "Send"]) |> actions([action, "Answer"]) |> connect()
  end

  defp message(run), do: %{run | messages: run.messages + 1}

  # The specification. Between two actions, the process does the work that it can do: it
  # sends a change, or takes a message of its mailbox.
  defp actions(run, names), do: %{run | model: names |> Enum.reduce(run.model, &step/2) |> work()}

  defp step(name, model), do: SpecModel.step!(model, name)
  defp work(model), do: SpecModel.settle(model, [{"Flush", []}, {"HandleMessage", []}])

  # The two states, and the page of the browser. The model has an empty mailbox: the real
  # page must have each message before the comparison.
  defp compare(run) do
    run = apply_change(run, SpecModel.get(run.model, "chunk"))
    model = SpecModel.to_map(run.model)

    until(fn -> Counter.messages() == run.messages end)

    until(fn ->
      page = :sys.get_state(run.page)

      {page.state, page.asked, page.changed, Counter.data() - run.first} ==
        {"#{model["at"]}", model["asked"], model["changed"], model["data"]}
    end)

    [url, data] = model["shown"]
    assert run.html == page(url, run.first + data)
    assert run.waits == model["asked"]
    run
  end

  defp apply_change(run, []), do: run

  defp apply_change(run, [_patch]) do
    assert_receive {:chunk, text}
    apply_change(actions(show(%{run | waits: false}, text), ["Apply"]), [])
  end

  # The real page

  defp page(url, data) do
    ~s(<head><?start name="document.1"><title>Page #{url}</title><?end></head><body><aria-live>) <>
      ~s(<?start name="page"><?start name="1">#{url}<?end> ) <>
      ~s(<?start name="2">#{data}<?end><?end></aria-live></body>)
  end

  # The first chunk has the name of the page, also when the page of the browser is current.
  # The test reads it, and asks for the next one.
  defp connect(run) do
    headers = %{"accept" => "text/event-stream"}

    response =
      fetch("http://localhost/?aria-version=#{run.version}", "#{run.url}", headers: headers)

    run = read(Map.put(run, :reader, ReadableStream.get_reader(response.body)))
    assert_receive {:chunk, text}
    [_, name] = Regex.run(~r/^event: page\ndata: (\S+) [\d.]+\n/, text)
    [page] = :pg.get_members(Page, name)

    run = run |> actions(["Connect"]) |> actions(["Ask"]) |> Map.merge(%{name: name, page: page})
    same = SpecModel.get(run.model, "chunk") == []
    assert same == not (text =~ ~r/^id: /m)
    run = show(run, text)
    if same, do: read(run), else: run |> actions(["Apply"]) |> read() |> actions(["Ask"])
  end

  defp read(run) do
    test = self()

    run.reader
    |> ReadableStreamDefaultReader.read()
    |> Web.Promise.then(&if not &1.done, do: send(test, {:chunk, &1.value}))

    %{run | waits: true}
  end

  # The browser of the test shows the changes of a chunk.
  defp show(run, text) do
    for event <- String.split(text, "\n\n", trim: true), reduce: run do
      run ->
        data = for "data: " <> line <- String.split(event, "\n"), do: line
        [version] = Regex.run(~r/^id: (.*)$/m, event, capture: :all_but_first) || [nil]

        if version,
          do: %{run | version: version, html: Patch.apply(run.html, Enum.join(data, "\n"))},
          else: run
    end
  end

  defp lose(run) do
    monitor = Process.monitor(run.page)
    cancel(run)
    assert_receive {:DOWN, ^monitor, :process, _page, :normal}
    run
  end

  defp cancel(run), do: Web.await(ReadableStreamDefaultReader.cancel(run.reader))

  defp submit(run, fault) do
    headers = %{"content-type" => "application/x-www-form-urlencoded"}
    headers = if run.name, do: Map.put(headers, "aria-live", run.name), else: headers

    fetch("http://localhost/", "#{run.url}",
      method: "POST",
      headers: headers,
      body: "click=#{fault}"
    )
  end

  defp fetch(url, param, init \\ []),
    do: Live.fetch(Counter, Request.new(url, init), %{"url" => param})
end
