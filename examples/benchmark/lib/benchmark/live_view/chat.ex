defmodule Benchmark.WithLiveView.Chat do
  @moduledoc false
  use Phoenix.LiveView

  alias Benchmark.Chat

  @impl Phoenix.LiveView
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(Benchmark.PubSub, "chat")

    {:ok,
     socket
     |> assign(page_title: "Chat", sent: 0)
     |> stream(:messages, Chat.last(:live_view))}
  end

  # A new `id` makes a new form, thus the input is empty.
  @impl Phoenix.LiveView
  def handle_event("send", %{"text" => text}, socket) do
    Chat.add(:live_view, text)
    {:noreply, update(socket, :sent, &(&1 + 1))}
  end

  @impl Phoenix.LiveView
  def handle_info({:message, message}, socket),
    do: {:noreply, stream_insert(socket, :messages, message, limit: -50)}

  @impl Phoenix.LiveView
  def render(assigns) do
    ~H"""
    <main>
      <h1 id="chat">Chat</h1>
      <div role="log" aria-labelledby="chat">
        <ol id="messages" phx-update="stream">
          <li :for={{id, message} <- @streams.messages} id={id}><b>{message.by}</b> {message.text}</li>
        </ol>
      </div>
      <form id={"send-#{@sent}"} phx-submit="send">
        <label>Message <input name="text" required></label>
        <button>Send</button>
      </form>
    </main>
    """
  end
end
