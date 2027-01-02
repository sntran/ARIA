defmodule ARIA.Test.BrowserCase do
  @moduledoc false
  # The tests in a true browser. They run only with the variable `BROWSER`.
  use ExUnit.CaseTemplate

  alias ARIA.Test.Browser

  using options do
    quote do
      import ARIA.Test.Browser
      import ARIA.Test.BrowserCase

      @moduletag :browser
      @moduletag timeout: 60_000
      _ = unquote(options)
    end
  end

  setup do
    if is_nil(Process.whereis(Browser)) do
      # The browser stays for the next test: it is not a child of this one.
      {:ok, _session} = Browser.start()
      ExUnit.after_suite(fn _result -> Browser.stop() end)
    end

    Process.register(self(), :browser_test)
    on_exit(fn -> for page <- pages(), do: Process.exit(page, :kill) end)
  end

  @doc """
  Starts a server for a plug. The result has its URL and its port. The options are `:port`,
  and the ones of `Browser.front/2`.
  """
  def serve(plug, options \\ []) do
    {port, options} = Keyword.pop(options, :port, 0)
    options = [plug: Browser.front(plug, options), ip: :loopback, port: port, startup_log: false]
    options = options ++ [thousand_island_options: [shutdown_timeout: 100]]
    server = ExUnit.Callbacks.start_supervised!({Bandit, options}, id: :server)
    {:ok, {_address, port}} = ThousandIsland.listener_info(server)
    %{url: "http://127.0.0.1:#{port}", port: port}
  end

  def stop_server, do: ExUnit.Callbacks.stop_supervised!(:server)

  @doc "The processes of the open pages."
  def pages do
    groups = for name <- :pg.which_groups(ARIA.Live.Page), is_binary(name), do: name
    pages = Enum.flat_map(groups, &:pg.get_members(ARIA.Live.Page, &1))
    pages |> Enum.uniq() |> Enum.filter(&Process.alive?/1)
  end
end
