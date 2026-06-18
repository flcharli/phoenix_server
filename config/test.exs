import Config

config :phoenix_server, PhoenixServerWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "test_secret_key_base_should_change",
  server: false

config :logger, level: :warning
