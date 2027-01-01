defmodule Benchmark.WithAria.Counter do
  @moduledoc false
  use ARIA.Live

  @impl ARIA.Live
  def init(_context), do: 0

  @impl ARIA.Live
  def submit(%{"add" => _}, count), do: count + 1

  @impl ARIA.Live
  def document(_count, page), do: Benchmark.Layout.document("Counter", page)

  @impl ARIA.Live
  def render(count) do
    ~HTML"""
    <main>
      <h1>Counter</h1>
      <form method="post">
        <output aria-label="Count">{{count}}</output>
        <button name="add">Add one</button>
      </form>
    </main>
    """
  end
end
