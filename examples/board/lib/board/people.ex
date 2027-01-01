defmodule Board.People do
  @moduledoc """
  The people who have a page open, and where they are. The process of each open page is in
  the list until it stops: when the browser closes the page, after a fault, or some time
  after a lost connection.

  A place is a term, for example `:board` or `{:ticket, 3}`. Only one person can be in
  a place `{:edit, 3}`.
  """

  use GenServer

  alias Web.BroadcastChannel

  def start_link([]), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "Puts the calling process in a place. The result is `:ok`, or `{:taken, name}`."
  def enter(name, place), do: GenServer.call(__MODULE__, {:enter, self(), name || "Guest", place})

  @doc "The names of the people, each with its places."
  def here, do: GenServer.call(__MODULE__, :here)

  @doc "The names of the people in one place."
  def at(place), do: for({name, places} <- here(), place in places, do: name)

  @impl GenServer
  def init([]), do: {:ok, %{}}

  @impl GenServer
  def handle_call({:enter, page, name, place}, _from, pages) do
    taken = for {_page, {other, {:edit, _id} = ^place}} <- pages, other != name, do: other

    case List.first(taken) do
      other when other != nil ->
        {:reply, {:taken, other}, pages}

      nil ->
        if not is_map_key(pages, page), do: Process.monitor(page)
        {:reply, :ok, changed(Map.put(pages, page, {name, place}))}
    end
  end

  def handle_call(:here, _from, pages) do
    here = pages |> Map.values() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    {:reply, Enum.sort(here), pages}
  end

  @impl GenServer
  def handle_info({:DOWN, _monitor, :process, page, _reason}, pages),
    do: {:noreply, changed(Map.delete(pages, page))}

  defp changed(pages) do
    channel = BroadcastChannel.new("people")
    BroadcastChannel.post_message(channel, :changed)
    BroadcastChannel.close(channel)
    pages
  end
end
