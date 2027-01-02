defmodule ARIA.Test.Controls do
  @moduledoc false
  # A page with each type of field. It shows the fields that it gets.
  use ARIA.Live

  @impl ARIA.Live
  def init(%{url: url}), do: %{sent: Web.URL.search(url), count: 0}

  @impl ARIA.Live
  def submit(%{"fault" => _}, _state), do: raise("a fault in submit/2")
  def submit(%{"reset" => _} = fields, state), do: {:reset, sent(fields, state)}
  def submit(fields, state), do: sent(fields, state)

  defp sent(fields, state) do
    sent = Enum.map_join(Enum.sort(fields), " ", fn {name, value} -> "#{name}=#{text(value)}" end)
    %{state | sent: sent, count: state.count + 1}
  end

  defp text(%Web.File{name: name, size: size}), do: "#{name}/#{size}"
  defp text(values) when is_list(values), do: Enum.map_join(values, ",", &text/1)
  defp text(value), do: value

  @impl ARIA.Live
  def render(state) do
    ~HTML"""
    <h1>Controls</h1>
    <output id="sent" aria-label="Sent">{{state.sent}}</output>
    <form id="form" method="post" enctype="multipart/form-data">
      <label>Text <input id="text" name="text" value="a"></label>
      <label>More <textarea id="more" name="more">first</textarea></label>
      <label>Kind
        <select id="kind" name="kind">
          <option value="1">One</option>
          <option value="2" selected>Two {{state.count}}</option>
          <optgroup label="Others"><option>Three</option><option disabled>Four</option></optgroup>
        </select>
      </label>
      <label>Many <select id="many" name="many[]" multiple><option>A</option><option>B</option><option>C</option></select></label>
      <fieldset>
        <legend>Size</legend>
        <label><input type="radio" id="small" name="size" value="S"> Small</label>
        <label><input type="radio" id="medium" name="size" value="M" checked> Medium</label>
      </fieldset>
      <label><input type="checkbox" id="agree" name="agree"> I agree</label>
      <label><input type="checkbox" id="news" name="news" value="yes" checked> News</label>
      <label>Locked <input id="locked" name="locked" value="x" readonly></label>
      <fieldset disabled><legend>Off</legend><label>Away <input id="away" name="away" value="x"></label></fieldset>
      <button id="send" name="send" value="1">Send</button>
      <button id="empty" name="reset" value="1">Send and empty</button>
      <button id="reset" type="reset">Reset</button>
      <button type="button" id="ask" command="--ask" commandfor="sent" value="5">Ask</button>
      <button id="fault" name="fault">Fault</button>
    </form>
    <label>Far <input id="far" form="form" name="far" value="f"></label>
    <form method="post"><input name="note" aria-label="Note"><input type="file" name="file" aria-label="File"><button>Upload</button></form>
    """
  end

  @impl ARIA.Live
  def document(_state, page),
    do:
      ~HTML|<!doctype html><html lang="en"><head><title>Controls</title></head><body>{{page}}</body></html>|
end

defmodule ARIA.Test.Static do
  @moduledoc false
  # A plug with no page of `ARIA.Live`: the option is the content of its HTML, or a function
  # that gets the connection.
  @behaviour Plug

  import Plug.Conn

  @impl Plug
  def init(options), do: options

  @impl Plug
  def call(conn, step) when is_function(step), do: step.(conn)
  def call(%{method: "GET", query_string: ""} = conn, html), do: html(conn, html)

  def call(conn, _html) do
    {:ok, body, conn} = read_body(conn)
    html(conn, "<p>#{conn.method} #{conn.request_path}?#{conn.query_string} #{body}</p>")
  end

  def html(conn, html, status \\ 200) do
    conn
    |> put_resp_content_type("text/html")
    |> send_resp(status, ~s(<!doctype html><html lang="en"><title>Static</title><body>#{html}))
  end
end

defmodule ARIA.Test.Finder do
  @moduledoc false
  # A live search with each type of field, and links.
  use ARIA.Live

  alias Web.URL

  @impl ARIA.Live
  def init(%{url: url, params: params}),
    do: %{search: URL.search(url), name: params["name"] || "all", count: 0}

  @impl ARIA.Live
  def channels(_state), do: ["finder"]

  @impl ARIA.Live
  def message(:add, state), do: %{state | count: state.count + 1}

  @impl ARIA.Live
  def render(state) do
    ~HTML"""
    <h1>{{state.name}} {{state.count}}</h1>
    <p>{{state.search}}</p>
    <form>
      <label>Text <input name="q"></label>
      <label>More <textarea name="more"></textarea></label>
      <label>Kind <select name="kind"><option>a</option><option>b</option></select></label>
      <label><input type="checkbox" name="new"> New</label>
      <label><input type="radio" name="size" value="s"> Small</label>
      <label><input type="radio" name="size" value="l"> Large</label>
      <input type="hidden" name="page" value="1">
      <button name="go" value="1">Go</button>
    </form>
    <form action="/finder/form"><input aria-label="Other" name="other"><button>Find</button></form>
    <a href="/finder/tea?q=tea&amp;new=on&amp;size=l">Tea</a> <a href="#main">Main</a>
    <a href="/controls">Controls</a> <a href="/plain">Plain</a>
    """
  end

  @impl ARIA.Live
  def document(state, page),
    do:
      ~HTML|<!doctype html><html lang="en"><head><title>{{state.name}}</title></head><body>{{page}}</body></html>|
end

defmodule ARIA.Test.Site do
  @moduledoc false
  use Plug.Router

  alias ARIA.Test.Controls
  alias ARIA.Test.Finder
  alias ARIA.Test.Static

  plug :match
  plug :dispatch

  match "/finder", to: Finder
  match "/finder/:name", to: Finder
  match "/controls", to: Controls
  match _, do: Static.html(conn, "<p>none</p>", 404)
end
