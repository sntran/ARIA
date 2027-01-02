defmodule ARIA.Test.Browser.Program do
  @moduledoc false
  # A program of the system that stops with the tests, also after a fault.

  # The shell stops the program and its children when the port closes its input.
  @script ~S"""
  set -m
  "$@" 2>&1 &
  while read -r _; do :; done
  kill -TERM -$!
  """

  @doc "Starts a program, and waits for a line, if there is one. The result has the groups of the expression."
  def start(name, arguments, line, env \\ []) do
    path = System.find_executable(name) || raise "There is no program #{name}."
    env = for {key, value} <- env, do: {to_charlist(key), to_charlist(value)}
    options = [:binary, line: 4096, env: env, args: ["-c", @script, name, path | arguments]]
    port = Port.open({:spawn_executable, System.find_executable("bash")}, options)
    {port, wait(port, name, line)}
  end

  defp wait(_port, _name, nil), do: []

  defp wait(port, name, line) do
    receive do
      {^port, {:data, {_end, text}}} ->
        case Regex.run(line, text, capture: :all_but_first) do
          nil -> wait(port, name, line)
          groups -> groups
        end
    after
      30_000 -> raise "The program #{name} did not start."
    end
  end

  def stop(port), do: Port.close(port)

  @doc "A port of the network that no program uses."
  def port do
    {:ok, socket} = :gen_tcp.listen(0, ip: :loopback)
    {:ok, port} = :inet.port(socket)
    :ok = :gen_tcp.close(socket)
    port
  end
end
