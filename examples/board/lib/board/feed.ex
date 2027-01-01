defmodule Board.Feed do
  @moduledoc """
  The events of the board for programs and for other servers, as server-sent events. Each
  stream starts with all the tickets, and then gets each change.
  """

  use GenServer
  use Web

  # A reader with more events in its queue is too slow. It connects again, and gets all.
  @queue 1_000
  @ping 15_000

  def start_link([]), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @impl Web
  def fetch(_request, _event) do
    source = %{
      start: fn controller -> GenServer.call(__MODULE__, {:start, controller}) end
    }

    Response.new(ReadableStream.new(source),
      headers: %{"content-type" => "text/event-stream", "cache-control" => "no-store"}
    )
  end

  @impl GenServer
  def init([]) do
    feed = self()
    Process.send_after(feed, :ping, @ping)
    BroadcastChannel.onmessage(BroadcastChannel.new("board"), &GenServer.cast(feed, &1.data))
    {:ok, []}
  end

  # This process reads the table after the changes before it, and gets each later change.
  @impl GenServer
  def handle_call({:start, controller}, _from, readers) do
    all = %{"all" => Board.Tickets.all(), "news" => Board.Tickets.news()}
    {:reply, :ok, send_all([controller], event(all)) ++ readers}
  end

  @impl GenServer
  def handle_cast(event, readers), do: {:noreply, send_all(readers, event(event))}

  @impl GenServer
  def handle_info(:ping, readers) do
    Process.send_after(self(), :ping, @ping)
    {:noreply, send_all(readers, ": ping\n\n")}
  end

  defp event(event), do: "data: #{JSON.encode!(event)}\n\n"

  defp send_all(readers, text), do: Enum.filter(readers, &send_text(&1, text))

  defp send_text(controller, text) do
    if ReadableStreamDefaultController.desired_size(controller) < -@queue do
      ReadableStreamDefaultController.close(controller)
      false
    else
      ReadableStreamDefaultController.enqueue(controller, text)
      true
    end
  rescue
    # The reader went away.
    TypeError -> false
  end
end
