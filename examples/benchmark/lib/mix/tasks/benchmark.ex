defmodule Mix.Tasks.Benchmark do
  @shortdoc "Compares ARIA with LiveView, and writes results.json"
  @moduledoc """
  Measures the same pages with ARIA and with Phoenix LiveView, and writes `results.json`:

      mix benchmark

  It needs approximately two minutes. `mix benchmark click-list` measures only the named
  cases, and writes no file.
  """

  use Mix.Task

  alias Benchmark.Client
  alias Benchmark.Server

  @libraries [:aria, :live_view]
  # LiveView has two forms for a list: a stream, and a usual list.
  @lists @libraries ++ [:live_view_list]
  @rounds 3
  @port 4100
  @file_name "results.json"

  # Each case has an action in an open page. `count` is the number of actions in one round.
  @actions [
    {"click", "/counter", 400, [{:click, "add", nil}]},
    {"click-list", "/products", 100, [{:click, "more", "500"}]},
    {"search", "/products", 30, [{:show, "?q=tea"}, {:show, "?q="}]},
    {"sort", "/products", 20, [{:show, "?sort=price"}, {:show, "?sort="}]},
    {"send", "/chat", 200, [{:send, [text: "Hello from a page"]}]}
  ]

  @opens [{"open", "/counter", 100}, {"open-list", "/products", 30}, {"open-chat", "/chat", 50}]

  @impl Mix.Task
  def run(names) do
    Mix.Task.run("loadpaths")
    Mix.Task.run("compile")
    Application.load(:benchmark)
    server = Server.start(@port)

    results =
      for {name, libraries, measure} <- cases(server), names == [] or name in names do
        # The libraries take turns, thus a slow moment of the computer is not only for one.
        rounds = for _round <- 1..@rounds, library <- libraries, do: {library, measure.(library)}
        result = {name, Map.new(libraries, &{&1, median(for {^&1, round} <- rounds, do: round)})}
        print(result)
        result
      end

    Server.stop(server)
    memory = if names == [] or "memory" in names, do: memory(), else: []
    Enum.each(memory, &print/1)

    if names == [] do
      # The results of `browser.js` stay.
      old = with {:ok, text} <- File.read(@file_name), do: JSON.decode!(text), else: (_ -> %{})
      new = Map.new(results ++ memory)
      File.write!(@file_name, JSON.encode!(Map.merge(Map.take(old, ["browser"]), new)))
    end
  end

  defp cases(server) do
    opens =
      for {name, path, count} <- @opens,
          do: {name, libraries(path), &open(server, &1, path, count)}

    actions =
      for {name, path, count, acts} <- @actions,
          do: {name, libraries(path), &act(server, &1, path, count, acts)}

    opens ++
      actions ++
      [
        {"message", @libraries, &message(server, &1)},
        {"back", @lists, &back(server, &1)},
        {"script", @libraries, &%{received: Client.script(&1, @port)}},
        {"first", @libraries, &first/1}
      ]
  end

  defp libraries("/products"), do: @lists
  defp libraries(_path), do: @libraries

  defp page(library, path, port \\ @port)
  defp page(:live_view_list, "/products", port), do: Client.open(:live_view, port, "/list")
  defp page(library, path, port), do: Client.open(library, port, path)

  # A visit with no script in the cache of the browser.
  defp first(library) do
    page = Client.open(library, @port, "/counter")
    {_sent, received} = Client.bytes(page)
    Client.close(page)
    %{received: received + Client.script(library, @port)}
  end

  # Opens a page `count` times, one after the other, until each one is live.
  defp open(server, library, path, count) do
    for _warm <- 1..5, do: Client.close(page(library, path))
    reads = Server.call(server, Benchmark.Products, :reads, [])

    {processor, pages} =
      Server.processor(server, fn ->
        for _page <- 1..count, do: time(fn -> page(library, path) end)
      end)

    reads = Server.call(server, Benchmark.Products, :reads, []) - reads
    {_time, page} = hd(pages)
    {sent, received} = Client.bytes(page)
    for {_time, page} <- pages, do: Client.close(page)

    Map.merge(times(pages), %{
      processor: processor / count,
      sent: sent,
      received: received,
      reads: reads / count
    })
  end

  # Does the actions in one open page, one after the other. Each one waits for its change.
  defp act(server, library, path, count, actions) do
    page = page(library, path)

    page =
      for(_warm <- 1..3, action <- actions, do: action) |> Enum.reduce(page, &Client.act(&2, &1))

    {sent, received} = Client.bytes(page)
    list = actions |> Stream.cycle() |> Enum.take(count)

    {processor, {times, page}} =
      Server.processor(server, fn ->
        Enum.map_reduce(list, page, fn action, page ->
          {time, page} = time(fn -> Client.act(page, action) end)
          {{time, nil}, page}
        end)
      end)

    {sent_now, received_now} = Client.bytes(page)
    Client.close(page)

    Map.merge(times(times), %{
      processor: processor / count,
      sent: (sent_now - sent) / count,
      received: (received_now - received) / count
    })
  end

  # One message in a chat with many open pages: the time until all of them have it.
  defp message(server, library, pages \\ 400, count \\ 10) do
    parent = self()

    readers =
      for _page <- 1..pages do
        spawn_link(fn ->
          page = Client.open(library, @port, "/chat")
          send(parent, :open)
          read(page, parent)
        end)
      end

    for _page <- readers, do: receive(do: (:open -> :ok))

    {processor, times} =
      Server.processor(server, fn ->
        for number <- 1..count do
          start = System.monotonic_time(:microsecond)

          :ok =
            Server.call(server, Benchmark.Chat, :add, [library, "All pages get number #{number}"])

          for _page <- readers, do: receive(do: ({:read, _page} -> :ok))
          {System.monotonic_time(:microsecond) - start, nil}
        end
      end)

    for reader <- readers, do: send(reader, :close)
    for _page <- readers, do: receive(do: (:closed -> :ok))
    Map.merge(times(times), %{processor: processor / count / pages})
  end

  defp read(page, parent) do
    receive do
      :close ->
        Client.close(page)
        send(parent, :closed)
    after
      0 ->
        case Client.try_wait(page, "All pages get number") do
          nil ->
            read(page, parent)

          page ->
            send(parent, {:read, self()})
            read(page, parent)
        end
    end
  end

  # The network goes away for a short time, and the page comes back. The server sees the
  # end of the old connection first.
  defp back(server, library, count \\ 50) do
    pages = for _page <- 1..count, do: page(library, "/products")

    {processor, pages} =
      Server.processor(server, fn -> for page <- pages, do: time(fn -> Client.lose(page) end) end)

    {_time, page} = hd(pages)
    {sent, received} = Client.bytes(page)
    for {_time, page} <- pages, do: Client.close(page)
    Map.merge(times(pages), %{processor: processor / count, sent: sent, received: received})
  end

  # The memory of an open page after 25 seconds with no work. Each case has its own server, and
  # they wait at the same time.
  defp memory do
    cases =
      for {name, path} <- [{"memory", "/counter"}, {"memory-list", "/products"}],
          library <- libraries(path),
          do: {name, path, library}

    cases
    |> Enum.with_index(1)
    |> Enum.map(fn {{name, path, library}, number} ->
      Task.async(fn ->
        # Each server uses two ports.
        port = @port + 2 * number
        server = Server.start(port)
        memory = memory(server, library, port, path)
        Server.stop(server)
        {name, library, %{memory: memory}}
      end)
    end)
    |> Task.await_many(60_000)
    |> Enum.group_by(&elem(&1, 0), fn {_name, library, result} -> {library, result} end)
    |> Enum.map(fn {name, result} -> {name, Map.new(result)} end)
  end

  defp memory(server, library, port, path, count \\ 200) do
    Client.close(page(library, path, port))
    Process.sleep(1_000)
    before = Server.memory(server)
    pages = for _page <- 1..count, do: page(library, path, port)
    Process.sleep(25_000)
    memory = (Server.memory(server) - before) / count
    for page <- pages, do: Client.close(page)
    memory
  end

  defp time(run) do
    start = System.monotonic_time(:microsecond)
    result = run.()
    {System.monotonic_time(:microsecond) - start, result}
  end

  defp times(list) do
    times = for({time, _result} <- list, do: time) |> Enum.sort()

    %{
      time: Enum.at(times, div(length(times), 2)),
      slow: Enum.at(times, div(length(times) * 95, 100))
    }
  end

  defp median(rounds) do
    for key <- Map.keys(hd(rounds)), into: %{} do
      {key, rounds |> Enum.map(& &1[key]) |> Enum.sort() |> Enum.at(div(length(rounds), 2))}
    end
  end

  defp print({name, result}) do
    for library <- Map.keys(result) do
      values = for {key, value} <- result[library], do: "#{key} #{round(value)}"

      Mix.shell().info(
        "#{String.pad_trailing(name, 12)} #{String.pad_trailing("#{library}", 14)} #{Enum.join(values, ", ")}"
      )
    end
  end
end
