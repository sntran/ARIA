defmodule Board.Import do
  @moduledoc """
  Imports a file with one ticket on each line: a JSON object, as in the export, or a title.
  A name that ends with `.gz` is a file with gzip.

  The file goes through streams, in the background. The table takes the next lines only
  after the last ones, thus the memory stays small, and the board works during the import.
  """

  use GenServer
  use Web

  @lines 100
  @line 20_000

  def start_link([]), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "Starts an import. Only one runs at the same time."
  def start(file, user), do: GenServer.call(__MODULE__, {:start, file, user})

  @doc "Stops the import. The tickets before the stop stay."
  def stop, do: GenServer.cast(__MODULE__, :stop)

  @doc "The import that runs or the last one: `%{by: _, count: _, status: _}`, or `nil`."
  def last, do: GenServer.call(__MODULE__, :last)

  @impl GenServer
  def init(nil), do: {:ok, nil}

  @impl GenServer
  def handle_call(:last, _from, last), do: {:reply, last && Map.delete(last, :controller), last}

  def handle_call({:start, _file, _user}, _from, %{status: :runs} = last),
    do: {:reply, {:error, "A different import runs now."}, last}

  def handle_call({:start, file, user}, _from, _last) do
    {process, controller} = {self(), AbortController.new()}

    sink =
      WritableStream.new(%{
        write: fn rows, _controller ->
          action = %{"action" => "import", "tickets" => rows, "by" => user}

          case Board.Tickets.run(action) do
            {:ok, _ticket} -> GenServer.cast(process, {:count, length(rows)})
            {:error, text} -> raise text
          end
        end
      })

    file
    |> tickets()
    |> ReadableStream.from()
    |> ReadableStream.pipe_to(sink, signal: controller.signal)
    |> Promise.then(
      fn _done -> GenServer.cast(process, {:end, "Done"}) end,
      fn reason -> GenServer.cast(process, {:end, message(reason)}) end
    )

    {:reply, :ok, changed(%{by: user, count: 0, status: :runs, controller: controller})}
  end

  @impl GenServer
  def handle_cast(:stop, last) do
    if last, do: AbortController.abort(last.controller)
    {:noreply, last}
  end

  def handle_cast({:count, count}, last),
    do: {:noreply, changed(%{last | count: last.count + count})}

  def handle_cast({:end, status}, last), do: {:noreply, changed(%{last | status: status})}

  # Web streams and the streams of Elixir go together.
  defp tickets(file) do
    bytes = File.stream(file)

    bytes =
      if String.ends_with?(file.name, ".gz"),
        do: ReadableStream.pipe_through(bytes, DecompressionStream.new("gzip")),
        else: bytes

    bytes
    |> ReadableStream.pipe_through(TextDecoderStream.new())
    |> Stream.transform(fn -> "" end, &lines/2, &{[&1], ""}, fn _rest -> :ok end)
    |> Stream.reject(&(String.trim(&1) == ""))
    |> Stream.map(&row/1)
    |> Stream.chunk_every(@lines)
  end

  defp lines(text, rest) do
    {lines, [rest]} = (rest <> text) |> String.split("\n") |> Enum.split(-1)
    if byte_size(rest) > @line, do: raise("A line is too long."), else: {lines, rest}
  end

  defp row(line) do
    case JSON.decode(line) do
      {:ok, %{"title" => _} = row} -> Map.take(row, ["title", "text", "column"])
      _other -> %{"title" => line}
    end
  end

  defp message(%{name: "AbortError"}), do: "Stopped"
  defp message(reason), do: if(is_exception(reason), do: Exception.message(reason), else: "Fault")

  defp changed(last) do
    channel = BroadcastChannel.new("import")
    BroadcastChannel.post_message(channel, :changed)
    BroadcastChannel.close(channel)
    last
  end
end
