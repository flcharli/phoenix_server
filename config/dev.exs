import Config

config :phoenix_server, PhoenixServerWeb.Endpoint,
  http: [ip: {0, 0, 0, 0}, port: 4000],
  check_origin: false,
  code_reloader: true,
  debug_errors: true,
  secret_key_base: "dev_secret_key_base_should_change",
  watchers: [
    esbuild: {Esbuild, :install_and_run, [:phoenix_server, ~w(--sourcemap=inline --watch)]},
    tailwind: {Tailwind, :install_and_run, [:phoenix_server, ~w(--watch)]}
  ],
  live_reload: [
    patterns: [
      ~r"lib/phoenix_server_web/(controllers|components|live|router)/.*(ex|heex)$",
      ~r"priv/static/.*(js|css|png|jpeg|jpg|gif|svg)$"
    ]
  ]

config :logger, :console, level: :debug
