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
    assert conn.resp_body =~ ~s(<output><?start name="count">41<?end></output>)
    assert conn.resp_body =~ "<title>Counter</title>"

    conn = router.call(conn(:post, "/counter/41", %{"add" => "1"}), router.init([]))
    assert conn.resp_body =~ ~s(<output><?start name="count">42<?end></output>)
    [_all, script] = Regex.run(~r/<script type="module" src="(.*?)">/, conn.resp_body)
    conn = router.call(conn(:get, "/counter/41" <> script), router.init([]))
    assert conn.resp_body == File.read!("priv/static/live.js")
  end

  test "the page in the documentation of ARIA.Live" do
    {:docs_v1, _, _, _, %{"en" => text}, _, _} = Code.fetch_docs(ARIA.Live)

    ~r/^    (defmodule MyApp.Counter do.*?^    end)$/ms
    |> Regex.run(text)
    |> compile("MyApp", "ARIA.ReadmeTest.Two")

    page = Module.concat(__MODULE__, Two.Counter)
    assert page.call(conn(:get, "/"), []).resp_body =~ ~s(<?start name="count">0<?end>)
  end
end
