import Config

config :logger, level: :warning

# The usual configuration of a new Phoenix application with Bandit.
config :benchmark, Benchmark.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  render_errors: [formats: [html: Benchmark.ErrorHTML], layout: false],
  pubsub_server: Benchmark.PubSub,
  live_view: [signing_salt: "benchmark"],
  check_origin: false

# The JSON of Elixir uses the fast one of Erlang/OTP.
config :phoenix, :json_library, JSON
