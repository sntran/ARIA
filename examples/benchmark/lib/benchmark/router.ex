defmodule Benchmark.Router do
  @moduledoc "The same pages two times: with `ARIA.Live`, and with Phoenix LiveView."

  use Phoenix.Router, helpers: false

  import Phoenix.LiveView.Router

  pipeline :aria do
    plug :fetch_session
    plug :put_secure_browser_headers
    plug :put_user
  end

  pipeline :live_view do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {Benchmark.Layout, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :put_user
  end

  scope "/aria" do
    pipe_through(:aria)

    match(:*, "/counter", Benchmark.WithAria.Counter, [])
    match(:*, "/products", Benchmark.WithAria.Products, [])
    match(:*, "/chat", Benchmark.WithAria.Chat, [])
  end

  scope "/live_view" do
    pipe_through(:live_view)

    live("/counter", Benchmark.WithLiveView.Counter)
    live("/products", Benchmark.WithLiveView.Products)
    live("/list", Benchmark.WithLiveView.List)
    live("/chat", Benchmark.WithLiveView.Chat)
  end

  get "/live_view.js", Benchmark.Script, []
  get "/", Web, Benchmark.Home

  # An application has a user in its session: the two libraries then get the same cookie.
  defp put_user(conn, _options),
    do: if(get_session(conn, :user), do: conn, else: put_session(conn, :user, "Ann"))
end
