defmodule Benchmark.WithLiveView.Counter do
  @moduledoc false
  use Phoenix.LiveView

  @impl Phoenix.LiveView
  def mount(_params, _session, socket),
    do: {:ok, assign(socket, count: 0, page_title: "Counter")}

  @impl Phoenix.LiveView
  def handle_event("add", _params, socket), do: {:noreply, update(socket, :count, &(&1 + 1))}

  @impl Phoenix.LiveView
  def render(assigns) do
    ~H"""
    <main>
      <h1>Counter</h1>
      <output aria-label="Count">{@count}</output>
      <button phx-click="add">Add one</button>
    </main>
    """
  end
end
