defmodule Benchmark.Endpoint do
  @moduledoc "The plugs of a new Phoenix application. Each request of the two libraries uses them."

  use Phoenix.Endpoint, otp_app: :benchmark

  @session [store: :cookie, key: "_benchmark", signing_salt: "session", same_site: "Lax"]

  socket("/live", Phoenix.LiveView.Socket,
    websocket: [connect_info: [session: @session]],
    longpoll: false
  )

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]
  plug Plug.Parsers, parsers: [:urlencoded, :multipart], pass: ["*/*"]
  plug Plug.MethodOverride
  plug Plug.Head
  plug Plug.Session, @session
  plug Benchmark.Router
end
