defmodule ARIA.Test.Browser do
  @moduledoc false
  # A true browser for the tests, with the standards of W3C. Chrome and Firefox have WebDriver
  # BiDi, over a WebSocket. WebKit has WebDriver, over HTTP.
  #
  #     BROWSER=chrome mix test --only browser
  #
  # `chrome` needs `chromedriver`, `firefox` needs only Firefox, and `webkit` needs
  # `WebKitWebDriver`, `MiniBrowser`, and a display, for example with `xvfb-run`.
  #
  # An expression is JavaScript. It can use `await`, `$(selector)` for an element, and
  # `$$(selector)` for a list of elements. Its value is JSON.

  import ExUnit.Assertions

  alias ARIA.Test.Browser.BiDi
  alias ARIA.Test.Browser.WebDriver

  @enforce_keys [:driver, :session, :tab]
  defstruct [:driver, :session, :tab]

  # This comes before the script of the page. It tells when the page has its stream.
  @before """
  window.test = { connections: 0, connected: false, errors: [], delays: [], closed: 0 };
  addEventListener("error", (event) => test.errors.push(event.message));
  addEventListener("unhandledrejection", (event) => test.errors.push(String(event.reason)));
  addEventListener("pagehide", () => test.connected = false);
  window.EventSource = class extends EventSource {
    constructor(...options) {
      super(...options);
      if (test.closed) test.delays.push(performance.now() - test.closed);
      test.closed = 0;
      this.addEventListener("page", () => setTimeout(() => {
        test.connected = true;
        test.connections++;
      }));
      this.addEventListener("error", () => {
        test.connected = false;
        if (this.readyState === EventSource.CLOSED) test.closed = performance.now();
      });
    }
  };
  """

  @doc "The name of the browser, or `nil`."
  def kind, do: System.get_env("BROWSER")

  @doc "Starts the browser. The tests have one browser."
  def start, do: driver().start(kind(), name: __MODULE__)

  def stop, do: if(Process.whereis(__MODULE__), do: GenServer.stop(__MODULE__))

  defp driver, do: if(kind() == "webkit", do: WebDriver, else: BiDi)

  @doc """
  A plug in front of the pages. The option `:without` is a list of the parts that the browser
  does not have for these pages, for example `"window.navigation"`. The option `:script` is a
  function that the plug calls before it sends the script. With the result `:none`, the page
  gets no script.
  """
  def front(plug, options \\ []) do
    parts = for part <- options[:without] || [], do: "delete #{part};\n"
    before = IO.iodata_to_binary([@before | parts])
    script = options[:script] || fn -> :ok end

    fn
      %{query_string: "aria-script=" <> _hash} = conn, _options ->
        script = script.()
        body = &if(script == :none, do: "", else: [before, &1])

        conn
        |> Plug.Conn.register_before_send(&%{&1 | resp_body: body.(&1.resp_body)})
        |> plug.call(plug.init([]))

      conn, _options ->
        plug.call(conn, plug.init([]))
    end
  end

  @doc "Opens a URL in a new tab, and waits for its stream. The tab closes after the test."
  def open(url) do
    page = load(url)
    connected(page)
    page
  end

  @doc "Opens a URL in a new tab. Does not wait for the stream."
  def load(url) do
    page = %__MODULE__{driver: driver(), session: __MODULE__, tab: driver().open(__MODULE__, url)}
    ExUnit.Callbacks.on_exit(fn -> page.driver.close(page.session, page.tab) end)
    page
  end

  @doc "Waits until the page has its stream, for a number of times."
  def connected(page, times \\ 1),
    do: soon(page, "window.test?.connected && test.connections >= #{times}", 15_000)

  @doc "Waits until the page lost its stream."
  def lost(page), do: soon(page, "!test.connected")

  @doc "The value of an expression in the page."
  def eval(page, expression) do
    code = """
    (async ($, $$) => JSON.stringify((await (#{expression})) ?? null))(
      (css) => document.querySelector(css), (css) => [...document.querySelectorAll(css)])
    """

    case page.driver.eval(page.session, page.tab, code) do
      {:ok, text} -> JSON.decode!(text)
      {:error, reason} -> flunk("#{expression}\n\n#{reason}")
    end
  end

  @doc "Waits until an expression is true. The page can change its document at that time."
  def soon(page, expression, time \\ 5000) do
    code =
      "(($, $$) => !!(#{expression}))((css) => document.querySelector(css), (css) => [...document.querySelectorAll(css)]) + ''"

    check = fn -> page.driver.check(page.session, page.tab, code) == {:ok, "true"} end
    wait(page, check, "This did not become true: #{expression}", time)
  end

  @doc """
  Clicks with the mouse on the element of a selector, or of a role and a name. Waits for the
  element, as a user does.
  """
  def click(page, locator) do
    check = fn -> page.driver.click(page.session, page.tab, locator) == :ok end
    wait(page, check, "The page has no element #{inspect(locator)}", 5000)
  end

  defp wait(page, check, message, time) do
    last = System.monotonic_time(:millisecond) + time
    check.() || wait_until(page, check, message, last)
    :ok
  end

  defp wait_until(page, check, message, last) do
    receive do
    after
      10 -> :ok
    end

    cond do
      check.() ->
        true

      System.monotonic_time(:millisecond) > last ->
        {:ok, html} =
          page.driver.check(page.session, page.tab, "document.documentElement.outerHTML")

        flunk("#{message}\n\n#{String.slice(html, 0, 4000)}")

      true ->
        wait_until(page, check, message, last)
    end
  end

  @doc "The `numbers` of the elements with a role and a name, as the browser computes them."
  def numbers(page, numbers, locator),
    do: page.driver.numbers(page.session, page.tab, numbers, locator)

  @doc "Types a text with the keyboard, in the element with the focus."
  def type(page, text), do: page.driver.type(page.session, page.tab, text)

  @doc "Clicks on a field, and replaces its text."
  def fill(page, locator, text) do
    click(page, locator)
    eval(page, "document.activeElement.select()")
    # The key Delete.
    type(page, if(text == "", do: "\uE017", else: text))
  end

  @doc "The errors of the scripts since the last call."
  def errors(page), do: eval(page, "test.errors.splice(0)")
end
