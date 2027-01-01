defmodule ARIA.Test.Poll do
  @moduledoc false
  # Waits for a condition that a different process makes true, with no fixed sleep.
  import ExUnit.Assertions

  def until(check, time \\ 5000),
    do: until_time(check, System.monotonic_time(:millisecond) + time)

  defp until_time(check, last) do
    cond do
      check.() ->
        :ok

      System.monotonic_time(:millisecond) > last ->
        flunk("the condition did not become true")

      true ->
        receive do
        after
          1 -> until_time(check, last)
        end
    end
  end
end
