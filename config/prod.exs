import Config

config :phoenix_server, PhoenixServerWeb.Endpoint,
	cache_static_manifest: "priv/static/cache_manifest.json"

config :logger, level: :info
