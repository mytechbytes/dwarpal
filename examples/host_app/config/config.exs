# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :host_app,
  ecto_repos: [HostApp.Repo],
  generators: [timestamp_type: :utc_datetime]

# Dwarpal: identity, workspaces and roles. Options and defaults are
# documented in Dwarpal.Config.
config :dwarpal,
  repo: HostApp.Repo,
  endpoint: HostAppWeb.Endpoint,
  mailer: HostApp.Mailer,
  pubsub: HostApp.PubSub,
  # Form errors in the package's components come from this app's translations.
  web: [gettext: HostAppWeb.Gettext],
  departments: [enabled: true],
  reauth: [enabled: true],
  # This app has no Oban, so deliveries wait for `Dwarpal.Webhooks.deliver/2`.
  # With Oban, leave `oban:` out and add `queues: [webhooks: 5]`.
  webhooks: [events: ["invoice.sent"], oban: false],
  api_keys: [scopes: ["invoice:read"], modes: [:bearer, :signed]],
  email: [from: {"HostApp", "no-reply@example.com"}],
  features: [
    csv_export: [
      name: "CSV export",
      description: "Download lists as CSV files.",
      default: true
    ]
  ],
  notifications: [
    kinds: [
      announcement: [name: "Announcements", email: true],
      account: [name: "Account and security", email: true, required: true]
    ]
  ],
  # The apps that run on this platform. A workspace can switch each on or off.
  apps: [
    invoices: [
      name: "Invoices",
      permissions: ["invoice:read", "invoice:create"],
      default: true
    ],
    reports: [name: "Reports", permissions: ["report:read"], default: false]
  ],
  roles: [
    owner: :all,
    admin: [
      "members:manage",
      "apps:manage",
      "settings:edit",
      "departments:manage",
      "invoice:read",
      "invoice:create",
      "report:read"
    ],
    manager: ["invoice:read", "invoice:create", "report:read"],
    member: ["invoice:read", "invoice:create"],
    viewer: ["invoice:read"]
  ]

# Configure the endpoint
config :host_app, HostAppWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: HostAppWeb.ErrorHTML, json: HostAppWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: HostApp.PubSub,
  live_view: [signing_salt: "+A6AkY2Y"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :host_app, HostApp.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  host_app: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  host_app: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
