defmodule Benchmark.Server do
  @moduledoc """
  The server in its own VM. Thus its processor time and its memory have nothing of the
  clients. The VM has 2 schedulers that do not wait in a loop: such a loop uses
  the processor, but does no work.
  """

  @flags ~w(+S 2 +sbwt none +sbwtdcpu none +sbwtdio none)c

  def start(port) do
    options = %{
      connection: :standard_io,
      args: @flags,
      env: [{~c"PORT", ~c"#{port}"}],
      wait_boot: 30_000
    }

    {:ok, server, _node} = :peer.start(options)
    # The paths come first, and in the same sequence: the protocols of Elixir are then
    # consolidated, as in a release.
    :ok = call(server, :code, :add_pathsa, [Enum.reverse(:code.get_path())])

    for {name, values} <- [benchmark: [], phoenix: [], logger: [], web: []],
        {key, value} <- Application.get_all_env(name) ++ values,
        do: :ok = call(server, :application, :set_env, [name, key, value, [persistent: true]])

    {:ok, _names} = call(server, :application, :ensure_all_started, [:benchmark])
    server
  end

  def stop(server), do: :peer.stop(server)

  def call(server, module, name, arguments),
    do: :peer.call(server, module, name, arguments, 60_000)

  @doc "The processor time of the server for the work of `run`, in microseconds."
  def processor(server, run) do
    before = runtime(server)
    result = run.()
    {(runtime(server) - before) * 1_000, result}
  end

  defp runtime(server), do: server |> call(:erlang, :statistics, [:runtime]) |> elem(0)

  @doc "All memory of the server in bytes, after a time with no work."
  def memory(server), do: call(server, :erlang, :memory, [:total])
end
