defmodule Board.Leader do
  @moduledoc """
  A server that follows a different board. It gets the tickets with an `EventSource`, and
  sends each change with `fetch`: the two servers need no Erlang distribution.
  """

  use GenServer
  use Web

  alias Board.Ticket

  def start_link(url), do: GenServer.start_link(__MODULE__, url, name: __MODULE__)

  @doc "The URL of the leader, or `nil`."
  def url, do: :persistent_term.get(__MODULE__, nil)

  @doc "Sends an action to the leader."
  def run(action) do
    body = JSON.encode!(action)

    response =
      await(
        fetch(url() <> "/api/actions",
          method: "POST",
          headers: %{"x-signature" => Board.Signature.sign("action", body)},
          body: body,
          signal: AbortSignal.timeout(5_000)
        )
      )

    case await(Response.json(response)) do
      %{"ticket" => nil} -> {:ok, nil}
      %{"ticket" => ticket} -> {:ok, Ticket.from_json(ticket)}
      %{"error" => text} -> {:error, text}
    end
  catch
    :exit, _reason -> {:error, "The other server does not answer. Try again."}
  end

  @impl GenServer
  def init(url) do
    :persistent_term.put(__MODULE__, url)
    source = EventSource.new(url <> "/api/events")
    EventSource.onmessage(source, &Board.Tickets.put(decode(&1.data)))
    {:ok, source}
  end

  defp decode(text) do
    event = JSON.decode!(text)
    for {key, value} <- event, into: %{}, do: {key, tickets(key, value)}
  end

  defp tickets(key, list) when key in ["all", "tickets"], do: Enum.map(list, &Ticket.from_json/1)
  defp tickets(_key, value), do: value
end
