defmodule ARIA do
  @moduledoc """
  Accessible rich interactive applications, with Web Standards.

    * `ARIA.Live` - a page that shows each change at once.
    * `ARIA.Template` - the templates of its HTML.
    * Islands - custom elements that the browser loads only when a page has them. See the
      guide [Islands](islands.md).

  This module is the plug, and the handler of `Web`, for the scripts of the library:

      get "/aria/:file", to: ARIA
  """

  alias Web.Request
  alias Web.Response
  alias Web.URL

  @scripts (for name <- ["live.js", "islands.js"], into: %{} do
              path = Path.join([__DIR__, "..", "priv", "static", name])
              @external_resource path
              {name, File.read!(path)}
            end)

  if Code.ensure_loaded?(Plug.Conn) do
    @doc false
    def init(options), do: options

    @doc false
    def call(conn, _options), do: Web.call(conn, &fetch/2)
  end

  @doc "The response with a script: `live.js`, or `islands.js`."
  def fetch(%{method: method} = request, _event) when method in ["GET", "HEAD"] do
    case @scripts[Path.basename(URL.pathname(URL.new(Request.url(request))))] do
      nil ->
        Response.new("Not Found", status: 404)

      script ->
        headers = %{"content-type" => "text/javascript", "cache-control" => "no-cache"}
        Response.new(script, headers: headers)
    end
  end

  def fetch(_request, _event),
    do: Response.new("", status: 405, headers: %{"allow" => "GET, HEAD"})
end
