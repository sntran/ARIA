defmodule Benchmark.WithAria.Chat do
  @moduledoc false
  use ARIA.Live

  alias Benchmark.Chat

  @impl ARIA.Live
  def init(_context), do: nil

  @impl ARIA.Live
  def channels(_state), do: ["chat"]

  @impl ARIA.Live
  def submit(%{"text" => text}, state) do
    Chat.add(:aria, text)
    {:reset, state}
  end

  @impl ARIA.Live
  def document(_state, page), do: Benchmark.Layout.document("Chat", page)

  @impl ARIA.Live
  def render(_state) do
    ~HTML"""
    <main>
      <h1 id="chat">Chat</h1>
      <div role="log" aria-labelledby="chat">
        <ol>{{for message <- Chat.last(:aria), do: message(message)}}</ol>
      </div>
      <form method="post">
        <label>Message <input name="text" required></label>
        <button>Send</button>
      </form>
    </main>
    """
  end

  defp message(message),
    do: ~HTML|<li id="message-{{message.id}}"><b>{{message.by}}</b> {{message.text}}</li>|
end
