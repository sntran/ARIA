defmodule ARIA.Test.Browser.WebDriver do
  @moduledoc false
  # A session of WebDriver: https://w3c.github.io/webdriver/. WebKit has no BiDi. Each command
  # is a request, and goes to the window that the session selected last.
  use GenServer

  alias ARIA.Test.Browser.Program
  alias Web.Response

  # The name of the field with the identifier of an element.
  @element "element-6066-11e4-a52e-4f735466cecf"

  # The elements with a role of their own that a test clicks.
  @controls "a, button, input, select, summary, textarea, [role]"

  @fields ["searchbox", "spinbutton", "textbox"]

  def start(kind, options), do: GenServer.start(__MODULE__, kind, options)

  def open(session, url), do: GenServer.call(session, {:open, url}, 30_000)
  def close(session, tab), do: run(session, tab, &command(&1, "DELETE", "/window"))

  def eval(session, tab, expression) do
    script = """
    const done = arguments[0];
    new Promise((resolve) => resolve(#{expression})).then(
      (value) => done({ value }), (error) => done({ error: String(error) }));
    """

    run(session, tab, fn url ->
      case command(url, "POST", "/execute/async", %{script: script, args: []}) do
        {:ok, %{"value" => value}} -> {:ok, value}
        {:ok, %{"error" => error}} -> {:error, error}
        {:error, error} -> {:error, error}
      end
    end)
  end

  # With no promise: a promise of a page that goes away has no answer.
  def check(session, tab, expression) do
    body = %{script: "return #{expression}", args: []}
    run(session, tab, &command(&1, "POST", "/execute/sync", body))
  end

  # A change of the page can remove the element at each step.
  def click(session, tab, locator) do
    run(session, tab, fn url ->
      with id when is_binary(id) <- locate(url, locator),
           {:ok, _null} <- command(url, "POST", "/element/#{id}/click", %{}) do
        :ok
      else
        _error_or_nil -> :none
      end
    end)
  end

  def type(session, tab, text) do
    actions =
      for key <- String.graphemes(text),
          type <- ["keyDown", "keyUp"],
          do: %{type: type, value: key}

    source = %{type: "key", id: "keyboard", actions: actions}
    {:ok, _null} = run(session, tab, &command(&1, "POST", "/actions", %{actions: [source]}))
    :ok
  end

  # The ones of these elements with a role and a name, by their attributes `data-number`.
  def numbers(session, tab, numbers, {role, name}) do
    run(session, tab, fn url ->
      for number <- numbers,
          id = locate(url, ~s([data-number="#{number}"])),
          computed?(url, id, role, name),
          do: number
    end)
  end

  defp locate(url, {role, name}) do
    {:ok, elements} = command(url, "POST", "/elements", css(@controls))

    Enum.find_value(elements, fn %{@element => id} ->
      if computed?(url, id, role, name), do: id
    end)
  end

  defp locate(url, selector) do
    case command(url, "POST", "/element", css(selector)) do
      {:ok, %{@element => id}} -> id
      {:error, _none} -> nil
    end
  end

  defp computed?(url, id, role, name) do
    with {:ok, label} <- command(url, "GET", "/element/#{id}/computedlabel"),
         {:ok, computed} <- command(url, "GET", "/element/#{id}/computedrole"),
         do: match?(role, name, computed, label),
         else: (_error -> false)
  end

  # For a field in its <label>, WebKit adds the value or a button of the field to the name,
  # and gives no role for a number.
  defp match?(role, name, computed, label) when role in @fields,
    do: computed in @fields and String.starts_with?(label <> " ", name <> " ")

  defp match?(role, name, computed, label), do: {role, name} == {computed, label}

  defp css(selector), do: %{using: "css selector", value: selector}

  defp run(session, tab, step), do: GenServer.call(session, {:run, tab, step}, 30_000)

  @impl GenServer
  def init("webkit") do
    {display, screen} = display()
    port = Program.port()
    env = [{"DISPLAY", display}, {"WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS", "1"}]
    {driver, _groups} = Program.start("WebKitWebDriver", ["--port=#{port}"], nil, env)
    url = "http://127.0.0.1:#{port}"
    ready(url)
    [browser | _] = Path.wildcard("/usr/lib/*/webkit*gtk-*/MiniBrowser")
    options = %{"webkitgtk:browserOptions" => %{binary: browser, args: ["--automation"]}}
    # The tests wait for the page: a page with values that come later can load for a long time.
    options = Map.put(options, :pageLoadStrategy, "none")
    capabilities = %{capabilities: %{alwaysMatch: options}}
    {:ok, %{"sessionId" => id}} = command(url, "POST", "/session", capabilities)
    url = "#{url}/session/#{id}"
    {:ok, first} = command(url, "GET", "/window")
    {:ok, %{url: url, first: first, programs: [driver | List.wrap(screen)]}}
  end

  # With no display, the browser gets one that shows nothing.
  defp display do
    if display = System.get_env("DISPLAY") do
      {display, nil}
    else
      display = ":#{rem(Program.port(), 1000) + 100}"
      {screen, _groups} = Program.start("Xvfb", [display, "-screen", "0", "1280x800x24"], nil)
      {display, screen}
    end
  end

  # The program tells nothing when it starts.
  defp ready(url) do
    case Web.await(Web.Promise.catch(Web.fetch(url <> "/status"), fn _error -> nil end)) do
      nil -> ready(url)
      _response -> :ok
    end
  end

  @impl GenServer
  def handle_call({:open, page}, _from, state) do
    # The selected window can be closed. The first one always stays.
    {:ok, _null} = command(state.url, "POST", "/window", %{handle: state.first})
    {:ok, %{"handle" => tab}} = command(state.url, "POST", "/window/new", %{type: "tab"})
    {:ok, _null} = command(state.url, "POST", "/window", %{handle: tab})
    {:ok, _null} = command(state.url, "POST", "/url", %{url: page})
    {:reply, tab, state}
  end

  def handle_call({:run, tab, step}, _from, state) do
    {:ok, _null} = command(state.url, "POST", "/window", %{handle: tab})
    {:reply, step.(state.url), state}
  end

  # The lines of the programs.
  @impl GenServer
  def handle_info({_program, {:data, _line}}, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_reason, state) do
    command(state.url, "DELETE", "")
    Enum.each(state.programs, &Program.stop/1)
  end

  defp command(url, method, path, body \\ nil) do
    init = [method: method, body: body && JSON.encode!(body)]

    case url
         |> Kernel.<>(path)
         |> Web.fetch(init)
         |> Web.await()
         |> Response.json()
         |> Web.await() do
      %{"value" => %{"error" => error, "message" => message}} -> {:error, "#{error}: #{message}"}
      %{"value" => value} -> {:ok, value}
    end
  end
end
