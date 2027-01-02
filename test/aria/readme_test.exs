defmodule ARIA.ReadmeTest do
  # The page and the router of `README.md`, and the page of `ARIA.Live`, work as they are.
  use ExUnit.Case, async: true

  import Plug.Test

  @readme File.read!("README.md")

  defp compile([_all, code | _rest], name, new),
    do: code |> String.replace(name, new) |> Code.compile_string()

  test "the page and the router of the README" do
    for code <- Regex.scan(~r/```elixir\n(defmodule .*?)```/s, @readme),
        do: compile(code, "MyApp", "ARIA.ReadmeTest.One")

    router = Module.concat(__MODULE__, One.Router)
    conn = router.call(conn(:get, "/counter/41"), router.init([]))
    assert conn.status == 200
    assert conn.resp_body =~ ~s(<output><?start name="1">41<?end></output>)
    assert conn.resp_body =~ "<title>Counter</title>"

    conn = router.call(conn(:post, "/counter/41", %{"add" => "1"}), router.init([]))
    assert conn.resp_body =~ ~s(<output><?start name="1">42<?end></output>)
    [_all, script] = Regex.run(~r/<script defer src="(.*?)">/, conn.resp_body)
    conn = router.call(conn(:get, "/counter/41" <> script), router.init([]))
    assert conn.resp_body =~ "new EventSource("

    # The test of the page in the README, in the guide, and in `ARIA.Test`.
    texts = [@readme, File.read!("guides/testing.md"), File.read!("lib/aria/test.ex")]

    for text <- texts do
      [[_all, test] | _rest] = Regex.scan(~r/ *test "a click.*?\n(.*?)\n *end\n/s, text)
      imports = "import ExUnit.Assertions\nimport ARIA.Test\n"
      Code.eval_string(imports <> String.replace(test, "MyApp", "ARIA.ReadmeTest.One"))
    end
  end

  test "the pages of all users share the data of a different server" do
    [_all, code] = Regex.run(~r/fetch\/2`.*?```elixir\n(.*?)```/s, @readme)
    [_all, setting] = Regex.run(~r/config :web, http_cache: :(\w+)/, @readme)
    test = self()

    server = fn conn, _options ->
      send(test, conn.request_path)

      conn
      |> Plug.Conn.put_resp_header("cache-control", "max-age=60")
      |> Plug.Conn.send_resp(200, ~s({"degrees": 21}))
    end

    options = [plug: server, port: 0, ip: :loopback, startup_log: false]
    {:ok, {_ip, port}} = ThousandIsland.listener_info(start_supervised!({Bandit, options}))

    compile(
      [
        nil,
        """
        defmodule MyApp.Weather do
          use ARIA.Live
          alias Web.Promise
          #{String.replace(code, "https://weather.example", "http://localhost:#{port}")}
          @impl ARIA.Live
          def submit(_fields, state), do: state
          @impl ARIA.Live
          def document(_state, page), do: ~HTML|<body>{{page}}</body>|
          @impl ARIA.Live
          def render(state), do: ~HTML|<p>{{state.city}}</p>{{weather(state.weather)}}|
          defp weather(%Promise{}), do: ~HTML|<p>wait</p>|
          defp weather(weather), do: ~HTML|<p>{{weather["degrees"]}}</p>|
        end
        """
      ],
      "MyApp",
      "ARIA.ReadmeTest.Three"
    )

    page = Module.concat(__MODULE__, Three.Weather)
    Application.put_env(:web, :http_cache, String.to_existing_atom(setting))
    on_exit(fn -> Application.delete_env(:web, :http_cache) end)

    for _user <- 1..3 do
      conn = %{conn(:get, "/") | path_params: %{"city" => "hanoi"}}
      assert page.call(conn, []).resp_body =~ ~r/>wait<.*<template for.*21<\?end>/s
    end

    assert_received "/hanoi"
    refute_received "/hanoi"
  end

  test "the page in the documentation of ARIA.Live" do
    {:docs_v1, _, _, _, %{"en" => text}, _, _} = Code.fetch_docs(ARIA.Live)

    ~r/^    (defmodule MyApp.Counter do.*?^    end)$/ms
    |> Regex.run(text)
    |> compile("MyApp", "ARIA.ReadmeTest.Two")

    page = Module.concat(__MODULE__, Two.Counter)
    assert page.call(conn(:get, "/"), []).resp_body =~ ~s(<?start name="1">0<?end>)
  end
end
