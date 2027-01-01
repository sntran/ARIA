defmodule Board.Tickets do
  @moduledoc """
  The data of the board, in the memory of this server.

  Each change is an action: a map that a page, a program, or a different server sends.
  One process does the actions one after the other. The pages read the table with no
  message to this process.

  Each change goes to the channels `"board"` and `"ticket-ID"` as an event: a map with
  `"tickets"`, `"deleted"`, and `"news"`.
  """

  use GenServer

  alias Board.Ticket
  alias Web.BroadcastChannel

  # Each visitor can change the board: the limits keep it small.
  @tickets 10_000
  @comments 200
  @title 120
  @text 4_000
  @news 8

  @index Board.Tickets.Index

  def start_link(titles), do: GenServer.start_link(__MODULE__, titles, name: __MODULE__)

  @doc "The ticket with an identifier of a URL, or `nil`."
  def get(id) do
    with {id, ""} <- Integer.parse(to_string(id)),
         [{^id, ticket}] <- :ets.lookup(__MODULE__, id),
         do: ticket,
         else: (_none -> nil)
  end

  @doc "All tickets, in no sequence."
  def all, do: :ets.select(__MODULE__, [{{:"$1", :"$2"}, [{:is_integer, :"$1"}], [:"$2"]}])

  @doc """
  The tickets of a column with a text in the title: the count, and the first ones, with the
  newest change first.

  A page shows few tickets of many. The index has the sequence and the titles, thus the page
  reads only the tickets that it shows.
  """
  def column(column, "", limit) do
    key = {{column, :_, :"$1"}, :_}

    first =
      case :ets.select(@index, [{key, [], [:"$1"]}], limit) do
        {ids, _next} -> tickets(ids)
        :"$end_of_table" -> []
      end

    {count(column), first}
  end

  def column(column, query, limit) do
    titles = :ets.select(@index, [{{{column, :_, :"$1"}, :"$2"}, [], [{{:"$1", :"$2"}}]}])
    query = String.downcase(query)
    found = for {id, title} <- titles, String.contains?(title, query), do: id
    {length(found), found |> Enum.take(limit) |> tickets()}
  end

  @doc "The number of the tickets in a column."
  def count(column), do: :ets.select_count(@index, [{{{column, :_, :_}, :_}, [], [true]}])

  # The index has the negative number: the last ticket is then the first one.
  defp tickets(ids), do: for(id <- ids, ticket = get(-id), do: ticket)

  @doc "The last changes, the newest first: maps with `\"text\"` and `\"at\"`."
  def news, do: :ets.lookup_element(__MODULE__, :news, 2)

  @doc """
  Does an action. The result is `{:ok, ticket}`, `{:ok, nil}`, or `{:error, text}`.

  A server with a leader sends the action there.
  """
  def run(%{"action" => _, "by" => _} = action) do
    if Board.Leader.url(),
      do: Board.Leader.run(action),
      else: GenServer.call(__MODULE__, {:run, action})
  end

  @doc "Puts an event of the leader in the table."
  def put(event), do: GenServer.call(__MODULE__, {:put, event})

  @impl GenServer
  def init(titles) do
    :ets.new(__MODULE__, [:named_table, :protected, read_concurrency: true])
    :ets.new(@index, [:named_table, :ordered_set, :protected, read_concurrency: true])
    :ets.insert(__MODULE__, {:news, []})
    for {title, id} <- Enum.with_index(titles, 1), do: insert(new(id, title, "Board"))
    {:ok, length(titles) + 1}
  end

  @impl GenServer
  def handle_call({:run, %{"by" => by} = action}, _from, next) do
    case change(action, next) do
      {:ok, news, changed} ->
        news = if news, do: [%{"text" => "#{by} #{news}", "at" => now()}], else: []
        news = Enum.take(news ++ news(), @news)
        event = %{"tickets" => [], "deleted" => [], "news" => news}
        event = Map.merge(event, changed)
        put_event(event)
        {:reply, {:ok, List.first(event["tickets"])}, next + length(event["tickets"])}

      {:error, _text} = error ->
        {:reply, error, next}
    end
  end

  def handle_call({:put, event}, _from, next) do
    put_event(event)
    {:reply, :ok, next}
  end

  defp put_event(event) do
    # The first event of a leader has all its tickets: each ticket of this table is then old.
    {tickets, deleted} =
      case event do
        %{"all" => tickets} -> {tickets, Enum.map(all(), & &1.id)}
        %{"tickets" => tickets, "deleted" => deleted} -> {tickets, deleted}
      end

    Enum.each(deleted, &delete/1)
    Enum.each(tickets, &insert/1)
    :ets.insert(__MODULE__, {:news, event["news"]})
    post("board", event)
    for id <- Enum.uniq(deleted ++ Enum.map(tickets, & &1.id)), do: post("ticket-#{id}", :changed)
  end

  defp change(%{"action" => "add", "title" => title, "by" => by}, next) do
    with {:ok, title} <- title(title), :ok <- space(1) do
      {:ok, "added “#{title}”", %{"tickets" => [new(next, title, by)]}}
    end
  end

  defp change(%{"action" => "import", "tickets" => rows, "by" => by}, next) when is_list(rows) do
    with :ok <- space(length(rows)) do
      tickets =
        for {row, id} <- Enum.with_index(rows, next), {:ok, title} <- [title(row["title"])] do
          column = if Ticket.column(row["column"]), do: row["column"], else: "todo"
          %{new(id, title, by) | column: column, text: text(row["text"], @text)}
        end

      {:ok, nil, %{"tickets" => tickets}}
    end
  end

  defp change(%{"id" => id, "by" => by} = action, _next) do
    case get(id) do
      nil -> {:error, "A different person deleted this ticket."}
      ticket -> change_ticket(action, ticket, by)
    end
  end

  defp change(_action, _next), do: {:error, "This action does not exist."}

  defp change_ticket(%{"action" => "move", "column" => column}, ticket, _by) do
    if name = Ticket.column(column),
      do: changed("moved “#{ticket.title}” to #{name}", %{ticket | column: column}),
      else: {:error, "This column does not exist."}
  end

  # The version tells if a different person edited the ticket after this person read it.
  defp change_ticket(%{"action" => "edit", "version" => version} = action, ticket, _by) do
    with true <- version == ticket.version || {:error, "A different person edited this ticket."},
         {:ok, title} <- title(action["title"]) do
      text = text(action["text"], @text)
      changed("edited “#{title}”", %{ticket | title: title, text: text, version: version + 1})
    end
  end

  defp change_ticket(%{"action" => "comment", "text" => text}, ticket, by) do
    case text(text, @text) do
      "" ->
        {:error, "Write a comment."}

      _text when length(ticket.comments) >= @comments ->
        {:error, "This ticket has too many comments."}

      text ->
        comments = ticket.comments ++ [%{by: by, text: text, at: now()}]
        changed("wrote a comment on “#{ticket.title}”", %{ticket | comments: comments})
    end
  end

  defp change_ticket(%{"action" => "delete"}, ticket, _by),
    do: {:ok, "deleted “#{ticket.title}”", %{"deleted" => [ticket.id]}}

  defp change_ticket(_action, _ticket, _by), do: {:error, "This action does not exist."}

  defp changed(news, ticket),
    do: {:ok, news, %{"tickets" => [%{ticket | at: now()}]}}

  defp new(id, title, by), do: %Ticket{id: id, title: title, by: by, at: now()}

  defp insert(ticket) do
    delete(ticket.id)
    :ets.insert(@index, {index(ticket), String.downcase(ticket.title)})
    :ets.insert(__MODULE__, {ticket.id, ticket})
  end

  defp delete(id) do
    if old = get(id), do: :ets.delete(@index, index(old))
    :ets.delete(__MODULE__, id)
  end

  defp index(ticket), do: {ticket.column, -ticket.at, -ticket.id}

  defp space(count) do
    if :ets.info(@index, :size) + count > @tickets,
      do: {:error, "The board is full."},
      else: :ok
  end

  defp title(title) do
    case text(title, @title) do
      "" -> {:error, "Write a title."}
      title -> {:ok, title}
    end
  end

  # A user can send each value: also a list, or a file.
  defp text(text, length) when is_binary(text),
    do: text |> String.trim() |> String.slice(0, length)

  defp text(_value, _length), do: ""

  defp now, do: System.system_time(:millisecond)

  defp post(name, message) do
    channel = BroadcastChannel.new(name)
    BroadcastChannel.post_message(channel, message)
    BroadcastChannel.close(channel)
  end
end
