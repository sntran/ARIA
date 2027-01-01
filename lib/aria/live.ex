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
  page of its URL.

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
  @script File.read!(@path)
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
  The state of the page of a URL: for the first request, for a new connection, and for a
  link. Examine the rights of the user here.
  """
  @callback init(context()) :: state()

  @doc """
  The new state after a form or a command. A command
  `<button command="--more" value="3">` gives `%{"more" => "3"}`. A user can send each
  value, also one that no button of the page has.
  """
  @callback submit(fields(), state()) :: state()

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
        {url, version} = version(context.url)
        Page.open(module, %{context | url: url}, Changes.versions(version))

      page != nil ->
        status(Page.show(page, module, context))

      URL.search(context.url) =~ ~r/^\?aria-script=/ ->
        script(URL.search(context.url))

      true ->
        html(module, module.init(context))
    end
  end

  defp respond(module, %{request: %{method: "HEAD"}} = context, _fields),
    do: html(module, module.init(context))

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
        submit(module, context, fields || fields(request))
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

  # `live.js` adds the version of its page to the URL, as the last parameter.
  defp version(url) do
    case Regex.run(~r/^(.*)[?&]aria-version=([\d.]*)$/s, URL.search(url)) do
      [_search, search, version] -> {URL.search(url, search), version}
      nil -> {url, ""}
    end
  end

  # A form with no script.
  defp submit(module, context, fields) do
    state = module.submit(fields, module.init(context))

    # The URL gives this state again: after a redirect, a reload does not send the form.
    if state == module.init(context),
      do: Response.new("", status: 303, headers: %{"location" => location(context.url)}),
      else: html(module, state)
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

  defp html(module, state) do
    {document, page} = document(module, state)

    element = [
      ~s(<aria-live version="#{Changes.version(page, document)}">),
      Changes.html(page),
      ~s(</aria-live><script type="module" src="#{@script_url}"></script>)
    ]

    Response.new(Changes.document_html(document, element),
      headers: %{
        "content-type" => "text/html; charset=utf-8",
        "cache-control" => "no-store",
        "vary" => "accept, aria-live"
      }
    )
  end

  # The URL has the hash of the script. A page of an old version gets the new script one time.
  defp script(url) do
    cache = if url == @script_url, do: "public, max-age=31536000, immutable", else: "no-cache"

    Response.new(@script,
      headers: %{"content-type" => "text/javascript", "cache-control" => cache}
    )
  end

  @doc false
  # The parts of the document, and the parts of the page.
  def document(module, state) do
    page = {:safe, [{:page, []}]}
    {Engine.parts(module.document(state, page)), Engine.parts(module.render(state))}
  end

  defp status(status),
    do: Response.new(nil, status: status, headers: %{"cache-control" => "no-store"})

  defp header(request, name), do: Headers.get(request.headers, name)
end
