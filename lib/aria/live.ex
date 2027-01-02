defmodule ARIA.Live do
  @moduledoc """
  A page that shows each change at once: a click of the user, and a change of a
  different user.

      defmodule MyApp.Counter do
        use ARIA.Live

        @impl ARIA.Live
        def init(_context), do: 0

        @impl ARIA.Live
        def submit(%{"add" => number}, count), do: count + String.to_integer(number)

        @impl ARIA.Live
        def render(count) do
          ~HTML\"\"\"
          <form method="post">
            <output>{{count}}</output>
            <button name="add" value="1">Add one</button>
          </form>
          \"\"\"
        end

        @impl ARIA.Live
        def document(_count, page) do
          ~HTML\"\"\"
          <!doctype html>
          <html lang="en">
            <head>
              <title>Counter</title>
            </head>
            <body>{{page}}</body>
          </html>
          \"\"\"
        end
      end

  ## The route

  The module does not know its URL. It is a plug, and the router gives its parameters
  to `c:init/1`:

      # Plug.Router
      match "/products/:id", to: MyApp.Product

      # Phoenix
      match :*, "/products/:id", MyApp.Product, []

  The module is also a handler of `Web`. A handler with its own routes gives the
  parameters to `fetch/3`.

  ## How it works

  A usual `<form method="post">`, or a `<button command="--name">`, makes each event.
  With no script, the browser sends the form, and gets the page. With the script
  `live.js`, the page has a stream of server-sent events, and a process on the server
  with its state. The process makes the page again after each event, compares it with the
  last one, and sends only the values that are different, each in a `<template for>`: see
  `ARIA.Template`.

  The script needs no tag in the document, and no route. The page adds the tag, and the
  script comes from the URL of the page with the query `?aria-script=`. The browser keeps
  it until the library changes. A `Content-Security-Policy` needs `script-src 'self'`.

  ## The process of a page

  The request for the HTML starts the process of the page. It calls `c:init/1`, makes the
  HTML, and then waits for the stream of the browser. Thus a page that a user opens calls
  `c:init/1` one time, and reads its data one time.

  When the connection goes away, the browser connects again by itself: this is a part of
  server-sent events. The process waits 15 seconds for it, and its state stays. The browser
  then gets the changes of that time in one event. A click or a link in that time goes to
  the server after the connection.

  `c:init/1` runs again, with a new process, in these cases:

    * the user opens or reloads the page;
    * the user opens a second tab: each tab has its own process;
    * the connection was away for more than 15 seconds, or the server started again. The
      browser then sends the current URL, and the text that the user typed stays. Thus put in
      the URL, or in a database, what must not be lost.

  A link to a different page calls the `c:init/1` of that page, in the same process.

  When the answer to a form or to a live search needs more than 1 second, the browser can
  show that the page loads: see [Accessibility](accessibility.md).

  The process stops at once when the user closes the page. A program that is not a browser
  never connects: its process stops after 15 seconds. When 1,000 processes wait for their
  first stream, more requests leave no process, and the connection of the browser makes one.

  The callbacks run in the process of the page, also for the first HTML. Thus they do not
  see the process dictionary of the request: a plug gives its values in the `assigns`.

  In a cluster, a request can come to a different node than the one with the process. The
  nodes find it with Erlang distribution. With no distribution, the load balancer must send
  each user to the same server.

  ## The document

  The values in `c:document/2` change too, in the same way: the title, a `<link rel="icon">`,
  a `<meta>`, the data of a search engine, the active link of a menu, and a number in the
  header:

      def document(state, page) do
        ~HTML\"\"\"
        <!doctype html>
        <html lang="en">
          <head>
            <title>{{state.name}}</title>
            <link rel="icon" href="/icons/{{state.status}}.svg">
            <script type="application/ld+json">{{data(state)}}</script>
          </head>
          <body>
            <nav>{{menu(state)}}</nav>
            <main>{{page}}</main>
          </body>
        </html>
        \"\"\"
      end

  Each page selects its document: it can be a function of a different module. A link to
  a different page of `ARIA.Live` keeps the process and the stream when only the values are
  different. When the HTML around them is different, for example in a different document for
  the pages of an administrator, or when the link goes to a different handler, the browser loads
  the page. Each link is a request to the router, thus the plugs of its route do their work.

  Two parts of a document change only when the browser loads a page:

    * a value in the tags `<html>`, `<head>`, and `<body>`;
    * a condition around the page.

  Write the tags `<head>` and `<body>` in a document that has values. A browser does not run
  a script that a change adds.

  Each open page has a connection. With HTTP/1.1, a browser makes at most six connections
  to a server: use HTTP/2 when a user opens many pages. A server that stops waits for its
  connections, for example 15 seconds in Bandit: set a shorter `shutdown_timeout`.

  A fault in a callback stops the process. The browser connects again, and gets the
  page of its URL. A fault in the callbacks for the first HTML goes to the request, as in
  a usual handler.

  ## Slow data

  A `Web.Promise` in the state becomes its value. The page shows at once, and `c:render/1`
  runs again with each value:

      def init(%{params: %{"id" => id}}) do
        %{
          product: Products.get(id),
          reviews: id |> Promise.resolve() |> Promise.then(&Reviews.all/1)
        }
      end

      defp reviews(%Promise{}), do: ~HTML"<p>The reviews come soon.</p>"
      defp reviews(reviews), do: ~HTML"<ul>{{for review <- reviews, do: review(review)}}</ul>"

  The promise is the value of a key of the state, or all the state. A promise that is in a
  different value, for example in a list, stays a promise.

  For the first HTML, each value comes as a `<template for>` at the end of the same response.
  The response ends after the last value, or after 30 seconds. Thus a browser with no script,
  and a search engine, get the values too. When the script starts, it opens the stream of
  events: the HTML then ends, and the other values are events.

  `c:submit/2` and `c:message/2` can also put a promise in the state. The page then operates
  during long work, and shows its result:

      def submit(%{"report" => year}, state) do
        %{state | report: year |> Promise.resolve() |> Promise.then(&Reports.make/1)}
      end

  These rules are the ones of a promise in JavaScript:

    * The function of `Web.Promise.then/3` runs in its own process. But the function of
      `Web.Promise.try/2` runs at once in the process of the page: the page waits for it.
    * A rejection with no `Web.Promise.catch/2` is a fault of the page, as an exception in a
      callback. Use `catch` to show something else in the place of the value:

          reviews: id |> Promise.resolve() |> Promise.then(&Reviews.all/1) |> Promise.catch(fn _ -> [] end)

  The page has its promises: when the user closes the page, their work stops. Do work that
  must not stop, such as a payment, in a different process.

  ## Security

    * `~HTML` escapes each value: see `ARIA.Template`.
    * A user can send each field with each value. `c:submit/2` must examine them, as each
      handler of a form.
    * A page of a different site cannot send a form: the status is then 403.
    * The state stays on the server. The process keeps the `assigns` of its request: after
      a sign-out, a different way must stop the open pages, for example a message of
      a channel.
    * A form with files is in memory. The setting `max_body_size` of `Web` limits it.
  """

  alias ARIA.Live.Changes
  alias ARIA.Live.Page
  alias ARIA.Template
  alias ARIA.Template.Engine
  alias Web.FormData
  alias Web.Headers
  alias Web.Request
  alias Web.Response
  alias Web.URL

  @path Path.join([__DIR__, "..", "..", "priv", "static", "live.js"])
  @external_resource @path
  # The browser gets the script with no comments. A function keeps its names out of the page.
  @script ~s|(() => {\n"use strict";\n| <>
            Regex.replace(~r/^ *\/\/.*\n/m, File.read!(@path), "") <> "})();\n"
  @script_url "?aria-script=" <> Base.encode16(:crypto.hash(:sha256, @script), case: :lower)

  @typedoc "The state of a page: any term."
  @type state :: term()

  @typedoc """
  The request of a page:

    * `:request` - the `Web.Request`, with the URL and the cookies;
    * `:url` - the URL, as a `Web.URL`;
    * `:params` - the parameters of the route, with text keys;
    * `:assigns` - the `assigns` of the `Plug.Conn`, for example the user that a plug of
      the application found.
  """
  @type context :: %{
          request: Request.t(),
          url: URL.t(),
          params: %{optional(String.t()) => String.t()},
          assigns: map()
        }

  @typedoc """
  The fields of a form, and the button of the click. A name with more than one value has
  a list. A file is a `Web.File`.
  """
  @type fields :: %{optional(String.t()) => value() | [value()]}
  @type value :: String.t() | Web.File.t()

  @doc """
  The state of the page of a URL. It runs one time for a page that the user opens, and for
  each link to the page. After a connection that was away for too long, it runs again: see
  "The process of a page". After a form with no script, it runs two times: when the URL gives
  the same state as the form, the browser gets a redirect.

  Examine the rights of the user here. The calling process is the process of the page: a
  monitor of it finds the end of the page.
  """
  @callback init(context()) :: state()

  @doc """
  The new state after a form or a command. A command
  `<button command="--more" value="3">` gives `%{"more" => "3"}`. A user can send each
  value, also one that no button of the page has.

  The form keeps the text of the user. With `{:reset, state}`, the browser resets the form:
  each field gets the value of its HTML again, as after `<button type="reset">`. Use it
  after a form for a new item, and not after an error:

      def submit(%{"comment" => text}, state) do
        case Comments.add(text) do
          :ok -> {:reset, %{state | error: nil}}
          {:error, error} -> %{state | error: error}
        end
      end

  The text that the user types while the form is on its way stays.
  """
  @callback submit(fields(), state()) :: state() | {:reset, state()}

  @doc """
  The names of the channels of a page. Each message of a `Web.BroadcastChannel` with one
  of these names goes to `c:message/2`. The default is no channel.
  """
  @callback channels(state()) :: [String.t()]

  @doc """
  The new state after a message of a channel. By default, the state does not change, and
  `c:render/1` reads the data again.
  """
  @callback message(data :: term(), state()) :: state()

  @doc "The content of the page."
  @callback render(state()) :: Template.t()

  @doc """
  The document around the page. `page` is the element `<aria-live>` with the content of
  `c:render/1`, and the script. The values of the document change too: see the module.
  """
  @callback document(state(), page :: Template.t()) :: Template.t()

  @optional_callbacks submit: 2, channels: 1, message: 2

  defmacro __using__([]) do
    quote do
      @behaviour ARIA.Live
      @before_compile ARIA.Live
      import ARIA.Template

      @doc false
      def call(conn, _options), do: ARIA.Live.call(conn, __MODULE__)

      @doc false
      def fetch(request, _event), do: ARIA.Live.fetch(__MODULE__, request)
    end
  end

  # A plug also has a function `init/1`: the router calls it with the options of the route.
  @doc false
  defmacro __before_compile__(env) do
    if Module.defines?(env.module, {:init, 1}, :def) do
      quote do
        defoverridable init: 1

        @doc false
        @impl ARIA.Live
        def init(context) when is_map(context), do: super(context)
        def init(options), do: options
      end
    end
  end

  if Code.ensure_loaded?(Plug.Conn) do
    @doc false
    def call(%Plug.Conn{} = conn, module) do
      Web.call(conn, fn request, _event ->
        context = context(request, conn.path_params, conn.assigns)
        respond(module, context, parsed(conn.body_params))
      end)
    end

    # `Plug.Parsers` took the body.
    defp parsed(params) when is_struct(params) or params == %{}, do: nil
    defp parsed(params), do: params
  end

  @doc """
  The response of the page `module`. A handler of `Web` with its own routes calls it with
  the parameters of the route:

      match = URLPattern.exec(@product, request.url)
      ARIA.Live.fetch(MyApp.Product, request, match.pathname.groups)
  """
  @spec fetch(module(), Request.t(), %{optional(String.t()) => String.t()}) :: Response.t()
  def fetch(module, request, params \\ %{}),
    do: respond(module, context(request, params, %{}), nil)

  defp context(request, params, assigns) do
    # A conn with no route has a struct in the place of the parameters.
    params = if is_struct(params), do: %{}, else: params
    %{request: request, url: URL.new(Request.url(request)), params: params, assigns: assigns}
  end

  defp respond(module, %{request: %{method: "GET"} = request} = context, _fields) do
    page = header(request, "aria-live")

    cond do
      header(request, "accept") == "text/event-stream" ->
        {url, id} = id(context.url)
        last = header(request, "last-event-id")
        Page.open(module, %{context | url: url}, id, last, zstd?(request)) || status(204)

      page != nil ->
        status(Page.show(page, module, context))

      # The browser closed the page. Each route of a page takes this method.
      closed = Regex.run(~r/[?&]aria-closed=([\w-]+)$/, URL.search(context.url)) ->
        status(Page.close(List.last(closed)))

      URL.search(context.url) =~ ~r/^\?aria-script=/ ->
        script(URL.search(context.url))

      true ->
        first(module, context, nil)
    end
  end

  defp respond(module, %{request: %{method: "HEAD"}} = context, _fields),
    do: first(module, context, nil)

  defp respond(module, %{request: %{method: method} = request} = context, fields) do
    page = header(request, "aria-live")

    cond do
      method != "POST" or not forms?(module) ->
        Response.new("", status: 405, headers: %{"allow" => "GET, HEAD, POST"})

      # A page of a different site cannot send a form with the cookies of the user.
      not same_site?(request, context.url) ->
        status(403)

      page != nil ->
        status(Page.submit(page, fields || fields(request)))

      true ->
        first(module, context, fields || fields(request))
    end
  end

  # The form can be the first request of a module that is not loaded.
  defp forms?(module), do: Code.ensure_loaded?(module) and function_exported?(module, :submit, 2)

  # The browser tells where the form came from. A program that is not a browser sends none
  # of the two header fields, and has no cookies of a user.
  defp same_site?(request, url) do
    case {header(request, "sec-fetch-site"), header(request, "origin")} do
      {nil, nil} -> true
      {nil, origin} -> URL.can_parse(origin) and URL.host(URL.new(origin)) == URL.host(url)
      {site, _origin} -> site in ["same-origin", "none"]
    end
  end

  # `live.js` adds the name and the version of its page to the URL, as the last parameter.
  defp id(url) do
    case Regex.run(~r{^(.*)[?&]aria-page=([\w-]*/[\d.]*)$}s, URL.search(url)) do
      [_search, search, id] -> {URL.search(url, search), id}
      nil -> {url, "/"}
    end
  end

  # The first HTML of a page, or the answer to a form with no script.
  defp first(module, context, fields) do
    headers = %{
      "content-type" => "text/html; charset=utf-8",
      "cache-control" => "no-store",
      "vary" => "accept, aria-live"
    }

    case Page.html(module, context, fields) do
      :redirect ->
        Response.new("", status: 303, headers: %{"location" => location(context.url)})

      {:html, html} ->
        Response.new(html, headers: headers)

      {:html, html, stream} ->
        zstd = zstd?(context.request)
        headers = if zstd, do: Map.put(headers, "content-encoding", "zstd"), else: headers
        Response.new(Page.html_stream(stream, html, zstd), headers: headers)
    end
  end

  # The location is relative: behind a proxy with TLS, the page does not know its scheme.
  # The dot makes sure that a path such as `//example.com` stays on this server.
  defp location(url),
    do: "./" <> List.last(String.split(URL.pathname(url), "/")) <> URL.search(url)

  defp fields(request) do
    # A form of a request gives each file as a stream. This step puts all the form in
    # memory, and a form has no field with an empty name.
    form = FormData.delete(Web.await(Request.form_data(request)), "")
    names = form |> Enum.map(fn [name, _value] -> name end) |> Enum.uniq()

    Map.new(names, fn name ->
      case FormData.get_all(form, name) do
        [value] -> {name, value}
        values -> {name, values}
      end
    end)
  end

  @doc false
  # The HTML of a document and its page. `id` is the name and the version of the page.
  # `script` is the tag of the script, or nothing.
  def html(document, page, id, script) do
    Changes.document_html(document, [
      ~s(<aria-live page="#{id}">),
      Changes.html(page),
      "</aria-live>",
      script
    ])
  end

  @doc false
  # The script starts after the end of the HTML. When values come later at the end, it starts
  # at once: WebKit does not start a script with the attribute `async` before the end.
  def script_tag(:end), do: ~s(<script defer src="#{@script_url}"></script>)
  def script_tag(:now), do: ~s(<script src="#{@script_url}"></script>)

  @doc false
  # The name and the version of the page after the part of the HTML in front of it.
  def mark(id), do: ~s(<aria-live page="#{id}"></aria-live>)

  # The URL has the hash of the script. A page of an old version gets the new script one time.
  defp script(url) do
    cache = if url == @script_url, do: "public, max-age=31536000, immutable", else: "no-cache"

    Response.new(@script,
      headers: %{"content-type" => "text/javascript", "cache-control" => cache}
    )
  end

  @doc false
  # The parts of the document. `old` is the parts from before a change.
  def document(module, state, old \\ nil),
    do: state |> module.document({:safe, [{:page, []}]}) |> Engine.parts(old)

  @doc false
  def page(module, state, old \\ nil), do: state |> module.render() |> Engine.parts(old)

  defp status(status),
    do: Response.new(nil, status: status, headers: %{"cache-control" => "no-store"})

  # A browser can refuse an encoding with the quality 0.
  defp zstd?(request) do
    encodings = request |> header("accept-encoding") |> to_string() |> String.replace(" ", "")
    encodings =~ ~r/(^|,)zstd(?!;q=0(\.0*)?(,|$))/
  end

  defp header(request, name), do: Headers.get(request.headers, name)
end
