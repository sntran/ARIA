import Config

# The largest form, thus the largest file of an import.
config :web, max_body_size: 5_000_000

config :board, port: if(config_env() == :test, do: 4002, else: 4000)

config :tailwind,
  version: "4.3.5",
  board: [
    args: ~w(--input=assets/board.css --output=priv/static/assets/board.css),
    cd: Path.expand("..", __DIR__)
  ]
