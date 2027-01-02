defmodule ARIA.Test.Browser.Pages.Count do
  @moduledoc false
  # A number, with a channel, and two links.
  use ARIA.Live

  alias ARIA.Test.Browser.Pages

  @impl ARIA.Live
  def init(%{params: %{"name" => name}}) do
    Pages.tell({:init, name})
    %{name: name, count: 0}
  end

  @impl ARIA.Live
  def channels(_state), do: ["count"]

  @impl ARIA.Live
  def message(:add, state), do: %{state | count: state.count + 10}

  @impl ARIA.Live
  def submit(_fields, state), do: %{state | count: state.count + 1}

  @impl ARIA.Live
  def render(state) do
    ~HTML"""
    <h1>{{state.name}} {{state.count}}</h1>
    <form method="post"><input name="free" aria-label="Free"><button name="add">Add</button></form>
    <a href="/count/b">b</a> <a href="/count/c">c</a>
    """
  end

  @impl ARIA.Live
  def document(state, page),
    do:
      ~HTML|<!doctype html><html lang="en"><head><title>{{state.name}} {{state.count}}</title></head><body>{{page}}</body></html>|
end

defmodule ARIA.Test.Browser.Pages.Document do
  @moduledoc false
  # A value in each part of a document.
  use ARIA.Live

  @impl ARIA.Live
  def init(%{params: %{"name" => name}}), do: %{name: name, count: 1}

  @impl ARIA.Live
  def submit(_fields, state), do: %{state | count: state.count + 1}

  @impl ARIA.Live
  def render(state) do
    ~HTML"""
    <h1>{{state.name}} {{state.count}}</h1>
    <form id="changes" method="post" class="n{{state.count}}"><input id="free" name="free"></form>
    <form id="stays" method="post">
      <input id="keep" name="keep">
      <button id="button" name="add" disabled="{{state.count > 50}}" data-count="{{state.count}}">B</button>
      <select id="select"><option>x</option><option value="{{state.count}}" selected="{{rem(state.count, 2) == 0}}">y{{state.count}}</option></select>
      <textarea id="text" name="text">{{state.count}}</textarea>
      <input id="initial" name="initial" value="{{initial(state.count)}}">
    </form>
    <table><tr id="row" class="n{{state.count}}"><td>1</td></tr></table>
    <svg id="svg" width="20" height="20"><circle r="{{state.count}}"/><text>{{state.count}}</text></svg>
    <div id="shadow"><template shadowrootmode="open"><b>{{state.count}}</b><slot></slot></template></div>
    <p id="both" class="{{state.count}}">text <i>{{state.name}}</i></p>
    """
  end

  @impl ARIA.Live
  def document(state, page) do
    ~HTML"""
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <title>{{state.name}} &amp; {{state.count}}</title>
        <meta name="description" content="Page {{state.name}}">
        <link rel="icon" href="data:image/svg+xml,{{icon(state.count)}}">
        <script type="application/ld+json">{"name": {{state.name <> "</script>"}}, "count": {{state.count}}}</script>
        <style>#both { --count: <%= state.count %> }</style>
      </head>
      <body>
        <nav>{{for name <- ["a", "b"], do: link(name, state)}} {{link("c", state)}}</nav>
        <form id="header" method="post"><button>{{state.count}}</button></form>
        <form id="search"><input id="query" name="q"></form>
        <main>{{page}}</main>
        <footer>{{state.name}}</footer>
      </body>
    </html>
    """
  end

  defp icon(count) do
    svg = "<svg xmlns='http://www.w3.org/2000/svg'><text>#{count}</text></svg>"
    URI.encode(svg, &URI.char_unreserved?/1)
  end

  defp link(name, state),
    do:
      ~HTML|<a id="link-{{name}}" href="/document/{{name}}" aria-current="{{state.name == name && "page"}}">{{name}}</a>|
end

defmodule ARIA.Test.Browser.Pages.Form do
  @moduledoc false
  # A form with each type of field. It is empty after its work.
  use ARIA.Live

  @impl ARIA.Live
  def init(_context), do: %{items: [], error: nil}

  @impl ARIA.Live
  def submit(%{"slow" => _} = fields, state) do
    Process.sleep(600)
    submit(Map.delete(fields, "slow"), state)
  end

  def submit(%{"text" => "bad"}, state), do: %{state | error: "This is bad."}

  def submit(fields, state) do
    item = Enum.map_join(["text", "more", "kind", "box"], "/", &fields[&1])
    {:reset, %{state | error: nil, items: state.items ++ [item]}}
  end

  @impl ARIA.Live
  def render(state) do
    ~HTML"""
    <ol>{{for {item, index} <- Enum.with_index(state.items), do: item(item, index)}}</ol>
    <form method="post" id="form">
      <input id="text" name="text" required>
      <textarea id="more" name="more">first</textarea>
      <select id="kind" name="kind"><option>a</option><option selected>b</option></select>
      <input type="checkbox" id="box" name="box">
      <button id="reset" name="reset" value="1">Send</button>
      <button id="slow" name="slow" value="1">Slow</button>
      <button type="reset" id="native">Reset</button>
      <output id="error">{{state.error}}</output>
    </form>
    <output id="far" form="form">{{length(state.items)}}</output>
    """
  end

  defp item(item, index), do: ~HTML|<li id="item-{{index}}">{{item}}</li>|

  @impl ARIA.Live
  def document(_state, page),
    do:
      ~HTML|<!doctype html><html lang="en"><head><title>Form</title></head><body>{{page}}</body></html>|
end

defmodule ARIA.Test.Browser.Pages.Search do
  @moduledoc false
  # A live search that needs 100 ms on the server. The text "slow" needs 1.8 seconds.
  use ARIA.Live

  alias ARIA.Test.Browser.Pages
  alias Web.URL
  alias Web.URLSearchParams

  @impl ARIA.Live
  def init(%{url: url}) do
    query = URLSearchParams.get(URL.search_params(url), "q") || ""
    Pages.tell({:init, query})
    Process.sleep(if query == "slow", do: 1800, else: 100)
    query
  end

  @impl ARIA.Live
  def render(query) do
    ~HTML"""
    <h1>{{query}}</h1>
    <form><input id="q" name="q" value="{{initial(query)}}"></form>
    <ul>{{for index <- 1..50, do: item(index, query)}}</ul>
    <a id="link" href="/search?q=link">link</a> <a id="hash" href="#item-3">hash</a>
    <input id="alone">
    """
  end

  defp item(index, query), do: ~HTML|<li id="item-{{index}}">{{query}} {{index}}</li>|

  @impl ARIA.Live
  def document(_query, page),
    do:
      ~HTML|<!doctype html><html lang="en"><head><title>Search</title></head><body>{{page}}</body></html>|
end

defmodule ARIA.Test.Browser.Pages.Wait do
  @moduledoc false
  # Buttons that need a time on the server. Their value is the time in milliseconds.
  use ARIA.Live

  @impl ARIA.Live
  def init(_context), do: 0

  @impl ARIA.Live
  def submit(%{"fault" => time}, _count), do: raise("a fault after #{sleep(time)}")

  def submit(%{"wait" => time}, count) do
    sleep(time)
    count + 1
  end

  defp sleep(time), do: time |> String.to_integer() |> Process.sleep()

  @impl ARIA.Live
  def render(count) do
    ~HTML"""
    <h1>{{count}}</h1>
    <form method="post">
      <input id="typed" name="typed">
      <button id="fast" name="wait" value="0">Fast</button>
      <button id="slow" name="wait" value="1800">Slow</button>
      <button id="other" name="wait" value="1200">Other</button>
      <button id="fault" name="fault" value="1500">Fault</button>
    </form>
    <a id="link" href="/wait?link=1">link</a>
    <a id="away" href="/away">away</a>
    <a id="file" href="/file" download="file.txt">file</a>
    <p id="text" style="height: 3000px">text</p>
    <button id="command" command="--wait" commandfor="text" value="1500">Command</button>
    """
  end

  @impl ARIA.Live
  def document(_count, page),
    do:
      ~HTML|<!doctype html><html lang="en"><head><title>Wait</title></head><body>{{page}}</body></html>|
end

defmodule ARIA.Test.Browser.Pages.Late do
  @moduledoc false
  # Two values that come later. The test gets the functions that give them.
  use ARIA.Live

  alias ARIA.Test.Browser.Pages
  alias Web.Promise

  @impl ARIA.Live
  def init(_context) do
    {name, give_name, _fail} = Promise.with_resolvers()
    {items, give_items, fail} = Promise.with_resolvers()
    Pages.tell({:late, give_name, give_items, fail})
    %{name: name, items: items, count: 0}
  end

  @impl ARIA.Live
  def submit(_fields, state), do: %{state | count: state.count + 1}

  @impl ARIA.Live
  def render(state) do
    ~HTML"""
    <h1>{{text(state.name)}}</h1>
    <form method="post"><input id="typed" name="typed"><button>{{state.count}}</button></form>
    <ul>{{items(state.items)}}</ul>
    """
  end

  defp text(%Promise{}), do: "…"
  defp text(text), do: text

  defp items(%Promise{}), do: ~HTML"<li>They come soon.</li>"
  defp items(items), do: for(item <- items, do: ~HTML|<li id="{{item}}">{{item}}</li>|)

  @impl ARIA.Live
  def document(state, page),
    do:
      ~HTML|<!doctype html><html lang="en"><head><title>{{text(state.name)}}</title></head><body>{{page}}<footer>{{text(state.name)}}</footer></body></html>|
end

defmodule ARIA.Test.Browser.Pages do
  @moduledoc false
  # The pages of the tests in a browser. A page tells the test each call of `init/1`.
  use Plug.Router

  plug :match
  plug :dispatch

  match "/count/:name", to: __MODULE__.Count
  match "/document/:name", to: __MODULE__.Document
  match "/form", to: __MODULE__.Form
  match "/late", to: __MODULE__.Late
  match "/search", to: __MODULE__.Search
  match "/wait", to: __MODULE__.Wait
  get "/file", do: send_resp(conn, 200, "file")

  match _,
    do: conn |> put_resp_content_type("text/html") |> send_resp(404, "<title>none</title>none")

  def tell(message), do: if(test = Process.whereis(:browser_test), do: send(test, message))
end
