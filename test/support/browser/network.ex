defmodule ARIA.Test.Network do
  @moduledoc false
  # The network between the browser and the server: a test can cut it. Each connection of the
  # browser goes to the server as it is.
  use GenServer

  def start_link(port), do: GenServer.start_link(__MODULE__, port)

  @doc "The port for the browser."
  def port(network), do: GenServer.call(network, :port)

  @doc "Closes each connection. The browser can connect again."
  def cut(network), do: GenServer.call(network, :cut)

  @doc "Closes each connection, and refuses the next ones."
  def down(network), do: GenServer.call(network, :down)

  @doc "Accepts connections again."
  def up(network), do: GenServer.call(network, :up)

  @doc "With `true`, the bytes of the server do not come to the browser."
  def lose(network, lose?), do: GenServer.call(network, {:lose, lose?})

  @impl GenServer
  def init(server) do
    state = %{
      server: server,
      port: 0,
      listener: nil,
      peers: %{},
      browsers: MapSet.new(),
      lose?: false
    }

    {:ok, listen(state)}
  end

  @impl GenServer
  def handle_call(:port, _from, state), do: {:reply, state.port, state}
  def handle_call(:cut, _from, state), do: {:reply, :ok, close(state)}
  def handle_call(:up, _from, state), do: {:reply, :ok, listen(state)}
  def handle_call({:lose, lose?}, _from, state), do: {:reply, :ok, %{state | lose?: lose?}}

  def handle_call(:down, _from, state) do
    :ok = :gen_tcp.close(state.listener)
    {:reply, :ok, close(%{state | listener: nil})}
  end

  @impl GenServer
  def handle_info({:connection, browser}, state) do
    {:ok, server} = :gen_tcp.connect(~c"127.0.0.1", state.server, [:binary, nodelay: true])
    :ok = :inet.setopts(browser, active: true)
    peers = Map.merge(state.peers, %{browser => server, server => browser})
    {:noreply, %{state | peers: peers, browsers: MapSet.put(state.browsers, browser)}}
  end

  def handle_info({:tcp, from, bytes}, state) do
    to = state.peers[from]
    lost? = state.lose? and to in state.browsers
    if to && not lost?, do: :gen_tcp.send(to, bytes)
    {:noreply, state}
  end

  def handle_info({_closed_or_error, from}, state), do: {:noreply, close(state, from)}
  def handle_info({:tcp_error, from, _reason}, state), do: {:noreply, close(state, from)}

  defp close(state, from) do
    {to, peers} = Map.pop(state.peers, from)
    for socket <- [from, to], socket, do: :gen_tcp.close(socket)
    %{state | peers: Map.delete(peers, to)}
  end

  defp close(state) do
    for {socket, _peer} <- state.peers, do: :gen_tcp.close(socket)
    %{state | peers: %{}, browsers: MapSet.new()}
  end

  defp listen(state) do
    options = [:binary, ip: :loopback, active: false, reuseaddr: true, nodelay: true]
    {:ok, listener} = :gen_tcp.listen(state.port, options)
    {:ok, port} = :inet.port(listener)
    network = self()
    spawn_link(fn -> accept(listener, network) end)
    %{state | port: port, listener: listener}
  end

  defp accept(listener, network) do
    with {:ok, socket} <- :gen_tcp.accept(listener) do
      :ok = :gen_tcp.controlling_process(socket, network)
      send(network, {:connection, socket})
      accept(listener, network)
    end
  end
end
