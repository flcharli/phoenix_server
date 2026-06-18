import Config

config :phoenix_server, PhoenixServerWeb.Endpoint,
  url: [host: "localhost"],
  secret_key_base: "dev_secret_key_base_should_change",
  http: [ip: {0, 0, 0, 0}, port: 4000],
  check_origin: false,
  pubsub_server: PhoenixServer.PubSub,
  live_view: [signing_salt: "something"]

config :esbuild,
  version: "0.25.0",
  phoenix_server: [
    args: ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

config :tailwind,
  version: "4.1.11",
  phoenix_server: [
    args: ~w(--input=assets/css/app.css --output=priv/static/assets/app.css),
    cd: Path.expand("..", __DIR__)
  ]

# Enable LiveView / Channels
config :phoenix, :json_library, Jason

config :logger, :console, format: "[$level] $message\n"

import_config "#{config_env()}.exs"
