defmodule Benchmark.Script do
  @moduledoc """
  The script of LiveView, as the one file `app.js` of a Phoenix application: the small files
  of the two packages, and the start of the socket. The server compresses it, as it does for
  the script of ARIA.
  """

  @behaviour Plug

  @files [
    Application.app_dir(:phoenix, "priv/static/phoenix.min.js"),
    Application.app_dir(:phoenix_live_view, "priv/static/phoenix_live_view.min.js")
  ]
  for file <- @files, do: @external_resource(file)

  @start """
  const token = document.querySelector("meta[name='csrf-token']").content;
  new LiveView.LiveSocket("/live", Phoenix.Socket, { params: { _csrf_token: token } }).connect();
  """
  @script Enum.map_join(@files, "\n", &File.read!/1) <> "\n" <> @start

  def script, do: @script

  @impl Plug
  def init(options), do: options

  @impl Plug
  def call(conn, _options) do
    conn
    |> Plug.Conn.put_resp_content_type("text/javascript")
    |> Plug.Conn.put_resp_header("cache-control", "public, max-age=31536000, immutable")
    |> Plug.Conn.send_resp(200, @script)
  end
end

defmodule Benchmark.ErrorHTML do
  @moduledoc false
  def render(template, _assigns), do: Phoenix.Controller.status_message_from_template(template)
end
