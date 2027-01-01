defmodule Board.Ticket do
  @moduledoc "One ticket, and its JSON."

  @derive JSON.Encoder
  @enforce_keys [:id, :title, :by, :at]
  defstruct [:id, :title, :by, :at, text: "", column: "todo", version: 1, comments: []]

  @type t :: %__MODULE__{}

  @doc "The columns, with their names on the page."
  def columns, do: [{"todo", "To do"}, {"doing", "In work"}, {"done", "Done"}]

  @doc "The name of a column, or `nil` for a text that is no column."
  def column(id), do: Enum.find_value(columns(), fn {column, name} -> column == id && name end)

  @doc "The ticket of a decoded JSON."
  def from_json(%{"id" => id, "title" => title, "by" => by, "at" => at} = json) do
    comments = for c <- json["comments"], do: %{by: c["by"], text: c["text"], at: c["at"]}

    %__MODULE__{
      id: id,
      title: title,
      by: by,
      at: at,
      text: json["text"],
      column: json["column"],
      version: json["version"],
      comments: comments
    }
  end
end
