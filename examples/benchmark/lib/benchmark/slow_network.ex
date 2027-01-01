defmodule Benchmark.SlowNetwork do
  @moduledoc """
  The same server through a slow network, on the next port: a TCP proxy that adds 50 ms in each
  direction, and gives 1.25 MB in a second. A phone with 4G has approximately these values.
  """

  use Task, restart: :permanent

  @delay 50
  @bytes_per_ms 1_250

  def start_link(port), do: Task.start_link(__MODULE__, :run, [port])

  def run(port) do
    options = [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}, backlog: 100]
    {:ok, listener} = :gen_tcp.listen(port + 1, options)
    accept(listener, port)
  end

  defp accept(listener, port) do
    {:ok, client} = :gen_tcp.accept(listener)
    {:ok, process} = Task.start(fn -> receive(do: (:go -> open(client, port))) end)
    :ok = :gen_tcp.controlling_process(client, process)
    send(process, :go)
    accept(listener, port)
  end

  # A new connection needs one round trip before its first byte.
  defp open(client, port) do
    Process.sleep(2 * @delay)

    {:ok, server} =
      :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false, nodelay: true])

    :ok = :inet.setopts(client, nodelay: true)
    other = Task.async(fn -> pump(client, server) end)
    pump(server, client)
    Task.await(other, :infinity)
  end

  # One process reads with no wait, and a second one writes each part at its time.
  defp pump(from, to) do
    writer = Task.async(fn -> write(to) end)
    read(from, writer.pid)
    Task.await(writer, :infinity)
  end

  defp read(from, writer) do
    case :gen_tcp.recv(from, 0) do
      {:ok, data} ->
        send(writer, {now() + @delay, data})
        read(from, writer)

      {:error, _reason} ->
        send(writer, :end)
    end
  end

  defp write(to) do
    receive do
      :end ->
        :gen_tcp.shutdown(to, :write)

      {time, data} ->
        Process.sleep(max(time - now(), 0) + div(byte_size(data), @bytes_per_ms))
        :gen_tcp.send(to, data)
        write(to)
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
