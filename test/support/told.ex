defmodule ARIA.Test.Told do
  @moduledoc false
  # A value that tells the process when it becomes a text.
  defstruct [:text]

  defimpl String.Chars do
    def to_string(%{text: text}) do
      send(self(), {:text, text})
      text
    end
  end
end
