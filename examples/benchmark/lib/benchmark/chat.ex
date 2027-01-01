defmodule Benchmark.Chat do
  @moduledoc """
  A chat with the last 50 messages. Each library has its own room, and gets a new message
  in its usual way: a `Web.BroadcastChannel`, or `Phoenix.PubSub`.
  """

  use GenServer

  @last 50

  def start_link([]), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "The last messages of a room, the oldest first."
  def last(room), do: :ets.lookup_element(__MODULE__, room, 2)

  @doc "Adds a message, and tells all pages."
  def add(room, text), do: GenServer.call(__MODULE__, {:add, room, text})

  @impl GenServer
  def init([]) do
    :ets.new(__MODULE__, [:named_table, read_concurrency: true])

    messages =
      for id <- 1..@last, do: %{id: id, by: "Ben", text: "This is the message with number #{id}."}

    for room <- [:aria, :live_view], do: :ets.insert(__MODULE__, {room, messages})
    {:ok, Web.BroadcastChannel.new("chat")}
  end

  @impl GenServer
  def handle_call({:add, room, text}, _from, channel) do
    messages = last(room)
    message = %{id: List.last(messages).id + 1, by: "Ann", text: text}
    :ets.insert(__MODULE__, {room, tl(messages) ++ [message]})

    case room do
      :aria -> Web.BroadcastChannel.post_message(channel, message.id)
      :live_view -> Phoenix.PubSub.broadcast(Benchmark.PubSub, "chat", {:message, message})
    end

    {:reply, :ok, channel}
  end
end
