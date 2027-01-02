# ARIA

Accessible Rich Internet Applications for Elixir, with Web Standards. The library
uses [Web](https://github.com/sntran/web), and works with each server that Plug
supports. A page needs no build step. It loads one script of 4 KB (compressed), and adds
the tag for it.

| Part | What it does |
| --- | --- |
| `ARIA.Live` | A page that shows each change at once: a click of the user, and a change of a different user. |
| `ARIA.Template` | The templates. The library finds the values that change, and gives a warning for a control with no name. |
| [Accessibility](guides/accessibility.md) | What HTML gives, what the library keeps, and how to check a page. |
| [Components](guides/components.md) | Functions that give HTML, with a declarative shadow root for the look. |
| [Templates of LiveView](guides/liveview-templates.md) | A page can use `~H` and function components. The library does not need LiveView. |

## A page

```elixir
defmodule MyApp.Counter do
  use ARIA.Live

  # One time for a page that the user opens, and for each link to it.
  @impl ARIA.Live
  def init(%{params: %{"start" => start}}), do: String.to_integer(start)

  # A form or a command.
  @impl ARIA.Live
  def submit(%{"add" => number}, count), do: count + String.to_integer(number)

  # The content of the page.
  @impl ARIA.Live
  def render(count) do
    ~HTML"""
    <h1>Counter</h1>
    <form method="post">
      <output>{{count}}</output>
      <button name="add" value="1">Add one</button>
    </form>
    """
  end

  # The document around it.
  @impl ARIA.Live
  def document(_count, page) do
    ~HTML"""
    <!doctype html>
    <html lang="en">
      <head>
        <title>Counter</title>
      </head>
      <body>{{page}}</body>
    </html>
    """
  end
end
```

`{{value}}` is an expression of Elixir: see `ARIA.Template`. In a loop, give each item
an `id`.

One click sends the form, and the server sends only the value that is different:

```html
<template for="1"><?start name="1">1<?end></template>
```

A form keeps the text of the user. For a new comment or a new product, give
`{:reset, state}` from `submit/2`: the browser then resets the form.

A screen reader reads the new number, because `<output>` is a live region of WAI-ARIA.
With no script, the browser sends the same form, and gets the page. The guide
[Accessibility](guides/accessibility.md) tells how to keep a page good for each person.

## The routes

The page does not know its URL. It is a plug, and the router gives it a route:

```elixir
defmodule MyApp.Router do
  use Plug.Router

  plug :match
  plug :dispatch

  match "/counter/:start", to: MyApp.Counter
end
```

In a router of Phoenix, use a pipeline with no `:accepts` and no `:protect_from_forgery`.
The first one refuses a stream of events. The page does the work of the second one: it
refuses a form of a different site.

```elixir
pipeline :aria do
  plug :fetch_session
  plug :put_secure_browser_headers
end

scope "/" do
  pipe_through :aria

  match :*, "/counter/:start", MyApp.Counter, []
end
```

In a handler of Web, with a `Web.URLPattern`:

```elixir
def fetch(request, _event) do
  if match = URLPattern.exec(@counter, request.url),
    do: ARIA.Live.fetch(MyApp.Counter, request, match.pathname.groups),
    else: Response.new("Not Found", status: 404)
end
```

A link from one page to a different page keeps the process and the stream. The browser
gets only the new content.

## One process for a page

The request for the HTML starts the process of the page, and the stream of the browser
connects to the same process. Thus `init/1` runs one time for a page that the user opens.

Server-sent events connect again by themselves, and tell the server the last event that
came. The process waits 15 seconds for the browser: after a short failure of the network,
the state, the typed text, and the clicks of that time stay. When the user closes the page,
the process stops at once.

When the answer to a form or to a live search needs more than 1 second, the browser can show
that the page loads, as for a link. The guide [Accessibility](guides/accessibility.md) tells more about waiting.

An idle page needs little memory: its processes hibernate, and the parts of a long list are
compressed. The events are compressed too, for a browser that can read Zstandard.

## The document

The values of the document change as the values of the page, with no load: the title, the
icon, the data of a search engine, or the active link of a menu.

```elixir
@impl ARIA.Live
def document(product, page) do
  ~HTML"""
  <!doctype html>
  <html lang="en">
    <head>
      <title>{{product.name}}</title>
      <link rel="icon" href="/icons/{{product.status}}.svg">
      <script type="application/ld+json">
        {"@context": "https://schema.org", "@type": "Product", "name": {{product.name}}}
      </script>
    </head>
    <body>{{page}}</body>
  </html>
  """
end
```

Pages can have different documents. The browser loads a page only when the HTML around
the values is different.

## The changes of other users

A page names its channels. Each message of a `Web.BroadcastChannel` with this name makes
the page again, and sends its changes:

```elixir
@impl ARIA.Live
def channels(_state), do: ["products"]
```

## Slow data

A promise in the state becomes its value. The browser shows the page at once, and the slow
data comes later:

```elixir
alias Web.Promise

@impl ARIA.Live
def init(%{params: %{"id" => id}}) do
  %{
    product: Products.get(id),
    reviews: id |> Promise.resolve() |> Promise.then(&Reviews.all/1)
  }
end

@impl ARIA.Live
def render(state) do
  ~HTML"""
  <h1>{{state.product.name}}</h1>
  <section aria-label="Reviews">{{reviews(state.reviews)}}</section>
  """
end

defp reviews(%Promise{}), do: ~HTML"<p>The reviews come soon.</p>"
defp reviews(reviews), do: ~HTML"<ul>{{for review <- reviews, do: review(review)}}</ul>"
```

The data comes at the end of the same HTML, as a `<template for>`, or as an event when the
script is there. Thus a search engine gets it too, and the page operates before it comes. A
form can also put a promise in the state, for long work: see "Slow data" in `ARIA.Live`.

## Data from a different server

`Web.fetch/2` gives a promise, thus the page does not wait for the other server:

```elixir
@impl ARIA.Live
def init(%{params: %{"city" => city}}) do
  weather = Web.fetch("https://weather.example/#{city}")
  %{city: city, weather: Promise.then(weather, &Web.Response.json/1)}
end
```

`Web` has the HTTP cache of the standards. With this setting, the pages of all users share
a response for the time that its header `Cache-Control` gives:

```elixir
config :web, http_cache: :shared
```

For a response that your code makes, use `Web.Cache`. The HTML of a page is not for a cache:
it has the name of the process of this page.

## Test a page

`ARIA.Test` does what a person does. It finds an element by its role and its name, as a screen
reader tells them, and it needs no browser:

```elixir
test "a click adds one" do
  page = open(MyApp.Router, "/counter/41")
  click(page, "button", "Add one")
  assert text(page, "status") == "42"
end
```

The test also fails for a field with no label, or for a button with no name. The guide
[Tests](guides/testing.md) tells more.

## Install

There is no release yet. The library needs Elixir 1.19 and Erlang/OTP 28, or later:

```elixir
{:aria, github: "sntran/ARIA"}
```

## Try it

```shell
cd examples/shop
mix deps.get
mix run --no-halt
```

Open <http://localhost:4000> in two windows, and click in one of them. The
[guide of the example](examples/shop/README.md) tells how to run it on Cloudflare Workers.

[The board](examples/board/README.md) is a larger application: a team board with drag, a
live search, an import, an API, a second server that follows the first one, and the
classes of Tailwind CSS. Its guide compares each part with LiveView.

[The benchmark](examples/benchmark/README.md) has the same pages with `ARIA.Live` and with
Phoenix LiveView, and measures the two.

## The standards

| Part | Standard |
| --- | --- |
| The values | [`{{value}}` of DOM Parts](https://github.com/WICG/webcomponents/blob/gh-pages/proposals/DOM-Parts-Declarative-Template.md), a proposal |
| The changes, and the slow data | [`<template for>`](https://github.com/WICG/declarative-partial-updates), with a fallback |
| A value that comes later | [`Promise`](https://tc39.es/ecma262/multipage/control-abstraction-objects.html#sec-promise-objects) |
| Server to browser, and the new connection | [Server-sent events](https://html.spec.whatwg.org/multipage/server-sent-events.html), with `Last-Event-ID` |
| Browser to server | Forms, and [commands](https://html.spec.whatwg.org/multipage/form-elements.html#attr-button-command) |
| Links, and the sign of a slow request | [Navigation API](https://html.spec.whatwg.org/multipage/nav-history-apis.html#navigation-api) |
| The URL of a live search | [`history.replaceState()`](https://html.spec.whatwg.org/multipage/nav-history-apis.html#dom-history-replacestate) |
| Components | [Declarative shadow DOM](https://html.spec.whatwg.org/multipage/scripting.html#attr-template-shadowrootmode) |
| Channels | [`BroadcastChannel`](https://html.spec.whatwg.org/multipage/web-messaging.html#broadcasting-to-other-browsing-contexts) |
