defmodule ARIA.Test.Browser.BiDi do
  @moduledoc false
  # A session of WebDriver BiDi: https://w3c.github.io/webdriver-bidi/. Each command is a
  # message on a `Web.WebSocketStream`, and its answer has the same `id`.
  use GenServer

  alias ARIA.Test.Browser.Program
  alias Web.Response
  alias Web.WebSocketStream
  alias Web.WritableStream
  alias Web.WritableStreamDefaultWriter

  @chrome %{
    webSocketUrl: true,
    "goog:chromeOptions": %{args: ["--headless=new", "--no-sandbox"]}
  }

  def start(kind, options), do: GenServer.start(__MODULE__, kind, options)

  def open(session, url) do
    %{"context" => tab} = call!(session, "browsingContext.create", %{type: "tab"})
    call!(session, "browsingContext.navigate", %{context: tab, url: url, wait: "none"})
    tab
  end

  def close(session, tab), do: call!(session, "browsingContext.close", %{context: tab})

  def eval(session, tab, expression) do
    params = %{expression: expression, target: %{context: tab}, awaitPromise: true}

    case call(session, "script.evaluate", params) do
      {:ok, %{"type" => "success", "result" => %{"value" => value}}} -> {:ok, value}
      {:ok, %{"exceptionDetails" => %{"text" => text}}} -> {:error, text}
      {:ok, other} -> {:error, inspect(other)}
      {:error, text} -> {:error, text}
    end
  end

  def check(session, tab, expression), do: eval(session, tab, expression)

  # A change of the page can remove the element at each step.
  def click(session, tab, locator) do
    # Chrome can wait for a tab behind with no end: it finds no role, and sends no input.
    call!(session, "browsingContext.activate", %{context: tab})

    with {:ok, id} <- locate(session, tab, locator),
         element = %{sharedId: id},
         {:ok, _result} <- call(session, "script.callFunction", scroll(tab, element)),
         actions = [
           %{type: "pointerMove", x: 0, y: 0, origin: %{type: "element", element: element}},
           %{type: "pointerDown", button: 0},
           %{type: "pointerUp", button: 0}
         ],
         {:ok, _result} <-
           perform(session, tab, %{type: "pointer", id: "mouse", actions: actions}) do
      :ok
    else
      _error -> :none
    end
  end

  # The mouse can go only to a part of the page that the window shows.
  defp scroll(tab, element) do
    code =
      ~S|(e) => e.scrollIntoViewIfNeeded ? e.scrollIntoViewIfNeeded() : e.scrollIntoView({block: "nearest"})|

    target = %{context: tab}
    %{functionDeclaration: code, arguments: [element], target: target, awaitPromise: false}
  end

  def type(session, tab, text) do
    actions =
      for key <- String.graphemes(text),
          type <- ["keyDown", "keyUp"],
          do: %{type: type, value: key}

    call!(session, "browsingContext.activate", %{context: tab})
    {:ok, _result} = perform(session, tab, %{type: "key", id: "keyboard", actions: actions})
    :ok
  end

  defp perform(session, tab, source) do
    call(session, "input.performActions", %{context: tab, actions: [source]})
  end

  # The browser finds the elements with a role and a name. The result is the numbers in
  # their attributes `data-number`.
  def numbers(session, tab, _numbers, {role, name}) do
    locator = %{type: "accessibility", value: %{role: role, name: name}}
    params = %{context: tab, locator: locator}
    %{"nodes" => nodes} = call!(session, "browsingContext.locateNodes", params)
    for %{"value" => %{"attributes" => %{"data-number" => number}}} <- nodes, do: number
  end

  defp locate(session, tab, locator) do
    locator =
      case locator do
        {role, name} -> %{type: "accessibility", value: %{role: role, name: name}}
        css -> %{type: "css", value: css}
      end

    case call(session, "browsingContext.locateNodes", %{context: tab, locator: locator}) do
      {:ok, %{"nodes" => [%{"sharedId" => id} | _]}} -> {:ok, id}
      none -> none
    end
  end

  def call!(session, method, params) do
    case call(session, method, params) do
      {:ok, result} -> result
      {:error, text} -> ExUnit.Assertions.flunk("#{method}: #{text}")
    end
  end

  def call(session, method, params),
    do: GenServer.call(session, {:command, method, params}, 30_000)

  @impl GenServer
  def init(kind) do
    {program, url} = launch(kind)
    %{readable: readable, writable: writable} = Web.await(WebSocketStream.new(url).opened)
    session = self()
    spawn_link(fn -> for text <- readable, do: send(session, {:text, text}) end)
    writer = WritableStream.get_writer(writable)
    state = %{program: program, writer: writer, count: 0, calls: %{}}

    {:ok,
     if(kind == "firefox", do: first(state, "session.new", %{capabilities: %{}}), else: state)}
  end

  # Chrome has a program between, and Firefox has the protocol itself.
  defp launch("chrome") do
    port = Program.port()
    arguments = ["--port=#{port}", "--disable-build-check"]
    {program, _groups} = Program.start("chromedriver", arguments, ~r/started successfully/)
    body = JSON.encode!(%{capabilities: %{alwaysMatch: @chrome}})

    response =
      Web.await(Web.fetch("http://localhost:#{port}/session", method: "POST", body: body))

    %{"value" => value} = Web.await(Response.json(response))
    %{"capabilities" => %{"webSocketUrl" => url}} = value
    {program, url}
  end

  defp launch("firefox") do
    directory = Path.join(System.tmp_dir!(), "aria-firefox-#{System.pid()}")
    File.mkdir_p!(directory)
    arguments = ["--headless", "--no-remote", "--profile", directory, "--remote-debugging-port=0"]
    {program, [url]} = Program.start("firefox", arguments, ~r/BiDi listening on (\S+)/)
    {program, url <> "/session"}
  end

  # A command before the first one of a test.
  defp first(state, method, params) do
    state = write(state, method, params, nil)
    id = state.count
    receive do: ({:text, text} -> %{"id" => ^id, "type" => "success"} = JSON.decode!(text))
    %{state | calls: %{}}
  end

  @impl GenServer
  def handle_call({:command, method, params}, from, state),
    do: {:noreply, write(state, method, params, from)}

  @impl GenServer
  def handle_info({:text, text}, state) do
    with %{"id" => id} = answer <- JSON.decode!(text),
         {from, calls} when from != nil <- Map.pop(state.calls, id) do
      GenServer.reply(from, result(answer))
      {:noreply, %{state | calls: calls}}
    else
      _event -> {:noreply, state}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_reason, state) do
    write(state, "browser.close", %{}, nil)
    Program.stop(state.program)
  end

  defp result(%{"type" => "success", "result" => result}), do: {:ok, result}
  defp result(%{"error" => error, "message" => message}), do: {:error, "#{error}: #{message}"}

  defp write(state, method, params, from) do
    id = state.count + 1
    text = JSON.encode!(%{id: id, method: method, params: params})
    Web.await(WritableStreamDefaultWriter.write(state.writer, text))
    %{state | count: id, calls: Map.put(state.calls, id, from)}
  end
end
