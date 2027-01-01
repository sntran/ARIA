defmodule Benchmark.Home do
  @moduledoc """
  The results, and the two libraries side by side. This page does not change, thus it is a
  usual handler of `Web`, with a template of `ARIA.Template`.
  """

  use Web, only: [Response]

  import ARIA.Template

  @results "results.json"
  @script "priv/static/compare.js"
  for file <- [@results, @script], do: @external_resource(file)
  @data @results |> File.read!() |> JSON.decode!()

  # The title of a table, and its rows: a text, a case, the value of the case, and its unit.
  # A list has two forms in LiveView: a stream, and a usual list (`live_view_list`).
  @tables [
    {"What the user sees on a slow network", "live_view",
     [
       {"Time until the page is live", "browser", "live", :milliseconds},
       {"Time from a click to the change", "browser", "click", :milliseconds}
     ]},
    {"The first visit", "live_view",
     [
       {"Script of the library", "script", "received", :bytes},
       {"HTML and script until the page is live", "first", "received", :bytes}
     ]},
    {"Open a page with 1,000 products", "live_view",
     [
       {"Bytes to the browser", "open-list", "received", :bytes},
       {"Processor time of the server", "open-list", "processor", :time},
       {"How many times the server reads the products", "open-list", "reads", :count}
     ]},
    {"Use a page: processor time of the server", "live_view",
     [
       {"A click on a counter", "click", "processor", :time},
       {"A click in one of 1,000 rows", "click-list", "processor", :time},
       {"A search in 1,000 rows", "search", "processor", :time},
       {"A sort of 1,000 rows", "sort", "processor", :time}
     ]},
    {"Use a page: bytes on the network", "live_view",
     [
       {"A click on a counter, to the server", "click", "sent", :bytes},
       {"A click on a counter, to the browser", "click", "received", :bytes},
       {"A search in 1,000 rows, to the browser", "search", "received", :bytes},
       {"A sort of 1,000 rows, to the browser", "sort", "received", :bytes}
     ]},
    {"Many pages", "live_view",
     [
       {"Memory of an idle page with a counter", "memory", "memory", :bytes},
       {"Memory of an idle page with 1,000 rows", "memory-list", "memory", :bytes},
       {"A chat message, processor time for each page", "message", "processor", :time}
     ]},
    {"The same list with no stream in LiveView", "live_view_list",
     [
       {"Open the page, bytes to the browser", "open-list", "received", :bytes},
       {"Open the page, processor time", "open-list", "processor", :time},
       {"A click in one of 1,000 rows, processor time", "click-list", "processor", :time},
       {"A sort of 1,000 rows, processor time", "sort", "processor", :time},
       {"A sort of 1,000 rows, bytes to the browser", "sort", "received", :bytes},
       {"Memory of an idle page", "memory-list", "memory", :bytes}
     ]},
    {"After a lost connection, with 1,000 rows", "live_view",
     [
       {"Bytes to the browser", "back", "received", :bytes},
       {"Processor time of the server", "back", "processor", :time}
     ]}
  ]

  @impl Web
  def fetch(_request, _event) do
    Response.new(IO.iodata_to_binary(to_iodata(page())),
      headers: %{"content-type" => "text/html;charset=utf-8"}
    )
  end

  defp page do
    ~HTML"""
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width">
        <title>ARIA and LiveView</title>
        <style><%= raw(style()) %></style>
      </head>
      <body>
        <main>
          <h1>ARIA and LiveView</h1>
          <p>
            The same pages two times, with the same HTML, the same data, and the same server. A shorter
            bar is better. The list of LiveView is a stream, if the title does not tell a different
            form. <code>mix benchmark</code> measures again, and the file <code>README.md</code>
            tells how.
          </p>
          {{for {title, other, rows} <- @tables, do: table(title, other, rows)}}
          <section aria-labelledby="try">
            <h2 id="try">Side by side</h2>
            <p>
              These are the two pages. The button does 20 clicks in each one, and measures the time until
              the page shows the change. <a href="{{slow()}}">Use a slow network</a>, or
              <a href="/#try">a fast one</a>.
            </p>
            <form>
              <label>Page <select name="page">
                <option value="counter">Counter</option>
                <option value="products">1,000 products</option>
              </select></label>
              <button>Do 20 clicks</button>
              <output></output>
            </form>
            <div class="frames">
              {{for {name, library} <- libraries(), do: frame(name, library)}}
            </div>
          </section>
        </main>
        <script type="module"><%= raw(script()) %></script>
      </body>
    </html>
    """
  end

  defp libraries, do: [{"ARIA", "aria"}, {"LiveView", "live_view"}]

  defp frame(name, library) do
    ~HTML"""
    <section aria-labelledby="{{library}}">
      <h3 id="{{library}}">{{name}}</h3>
      <iframe title="Page with {{name}}" src="/{{library}}/counter" data-library="{{library}}"></iframe>
    </section>
    """
  end

  defp table(title, other, rows) do
    ~HTML"""
    <table>
      <caption>{{title}}</caption>
      <thead>
        <tr><td></td><th scope="col">ARIA</th><th scope="col">LiveView</th><th scope="col">Result</th></tr>
      </thead>
      <tbody>{{for row <- rows, do: row(row, other)}}</tbody>
    </table>
    """
  end

  defp row({text, name, key, unit}, other) do
    [aria, live_view] =
      values = for library <- ["aria", other], do: @data[name][library][key]

    largest = max(Enum.max(values), 0.001)

    ~HTML"""
    <tr>
      <th scope="row">{{text}}</th>
      <td class="aria">{{format(aria, unit)}}<i style="inline-size: {{percent(aria, largest)}}%"></i></td>
      <td>{{format(live_view, unit)}}<i style="inline-size: {{percent(live_view, largest)}}%"></i></td>
      <td>{{compare(aria, live_view)}}</td>
    </tr>
    """
  end

  defp percent(value, largest), do: Float.round(100 * value / largest, 1)

  defp compare(aria, live_view) do
    factor = max(aria, live_view) / max(min(aria, live_view), 0.001)

    cond do
      factor < 1.15 -> "Almost the same"
      aria < live_view -> "ARIA: #{factor(factor)} less"
      true -> "LiveView: #{factor(factor)} less"
    end
  end

  defp factor(factor) when factor < 10, do: "#{Float.round(factor, 1)} times"
  defp factor(factor), do: "#{round(factor)} times"

  defp format(value, :count), do: "#{round(value)}"
  defp format(value, :milliseconds), do: "#{round(value)} ms"
  defp format(value, :time) when value < 995, do: "#{round(value)} µs"
  defp format(value, :time), do: "#{Float.round(value / 1_000, 1)} ms"
  defp format(value, :bytes) when value < 1_000, do: "#{round(value)} B"
  defp format(value, :bytes) when value < 99_950, do: "#{Float.round(value / 1_000, 1)} KB"
  defp format(value, :bytes), do: "#{round(value / 1_000)} KB"

  defp slow, do: "http://localhost:#{Benchmark.Application.port() + 1}/#try"

  defp script, do: unquote(File.read!(@script))

  defp style do
    """
    :root {
      color-scheme: light dark; font: 1rem/1.5 system-ui, sans-serif;
      --text: light-dark(#191919, #efefef); --quiet: light-dark(#5c5c5c, #a8a8a8);
      --line: light-dark(#e2e2e2, #3a3a3a); --bar: light-dark(#f47230, #e76624);
      background: light-dark(#fff, #191919); color: var(--text);
    }
    body { max-inline-size: 60rem; margin: 2rem auto; padding-inline: 1rem }
    h1, h2, caption { line-height: 1.25; text-wrap: balance }
    table { inline-size: 100%; border-collapse: collapse; margin-block: 2.5rem; table-layout: fixed }
    caption { text-align: start; font-size: 1.25rem; font-weight: 600; padding-block-end: .5rem }
    th, td { text-align: start; vertical-align: top; padding: .5rem 1rem .5rem 0;
      border-block-end: 1px solid var(--line); font-weight: 400; font-variant-numeric: tabular-nums }
    thead th { color: var(--quiet); font-size: .875rem; padding-block: .25rem }
    thead th::before { content: ""; display: inline-block; inline-size: .625rem; block-size: .625rem;
      border-radius: 2px; background: var(--bar); margin-inline-end: .5rem }
    thead th:last-child::before { display: none }
    thead th:nth-child(2), .aria { --bar: light-dark(#257de0, #338ced) }
    i { display: block; block-size: .5rem; min-inline-size: 2px; background: var(--bar);
      border-start-end-radius: 4px; border-end-end-radius: 4px; margin-block-start: .25rem }
    .frames { display: grid; grid-template-columns: repeat(auto-fit, minmax(18rem, 1fr)); gap: 1rem }
    iframe { inline-size: 100%; block-size: 22rem; border: 1px solid var(--line); border-radius: .5rem }
    form { display: flex; flex-wrap: wrap; gap: .5rem 1rem; align-items: center }
    button, select { font: inherit; padding: .25rem .75rem }
    a { color: inherit }
    @media (max-width: 40rem) {
      table, caption, tbody, tr, th, td { display: block }
      table { display: block } thead { display: none }
      tr { border-block-end: 1px solid var(--line); padding-block: .5rem }
      tr > * { border: 0; padding-block: .125rem }
      tbody th { font-weight: 600 }
      tbody td:nth-of-type(1)::before { content: "ARIA " } tbody td:nth-of-type(2)::before { content: "LiveView " }
    }
    @media (forced-colors: active) { i { background: CanvasText } .aria i { background: Highlight } }
    """
  end
end
