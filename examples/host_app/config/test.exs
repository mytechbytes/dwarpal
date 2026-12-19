import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :host_app, HostApp.Repo,
  username: "postgres",
  password: "postgres",
  hostname: System.get_env("DWARPAL_DB_HOST", "localhost"),
  port: String.to_integer(System.get_env("DWARPAL_DB_PORT", "5433")),
  database: "host_app_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :host_app, HostAppWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "pVJ33P+r3yL6sscHF/lD8HGbUNn5rcdg3jGNnnXTLu3vYjqtKyjkOZgzMO70knwD",
  server: false

# In test we don't send emails
config :host_app, HostApp.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# Cheap hashing keeps the suite fast.
config :argon2_elixir, t_cost: 1, m_cost: 8

# Sign in with Google and Microsoft runs against a fake provider in tests.
config :dwarpal,
  sign_in: [
    google: [enabled: true, strategy: Dwarpal.Test.FakeStrategy],
    microsoft: [enabled: true, strategy: Dwarpal.Test.FakeStrategy]
  ],
  google: [client_id: "test-google-id", client_secret: "test-google-secret"],
  microsoft: [client_id: "test-microsoft-id", client_secret: "test-microsoft-secret"],
  # Two-factor is available in tests (key set); accounts opt in by enrolling.
  encryption_key: "2qbKhVXjxYdZCvNfJHa3A2b/u7AqomTXX8lRD/PsxIk=",
  two_factor: [enabled: true, issuer: "HostApp", recovery_codes: 4],
  # API tokens available in tests (signing secret set).
  token_signing_secret: "x6+3Dhi5XGzNOrfsSypouF6D+3aAgHDgIWlIFoeEuhM=",
  api_tokens: [enabled: true],
  service_tokens: [enabled: true]

# Tests share the app's rate-limit counters, so keep the limits wide. The tests
# of the limits themselves use their own addresses and emails.
config :dwarpal,
  rate_limits: [
    sign_in: {20, :minute},
    magic_link: {20, :minute},
    reset_password: {20, :minute},
    invite: {200, :hour}
  ]

# Uploaded profile pictures go to a throwaway folder.
config :dwarpal, storage: [local: [root: Path.join(System.tmp_dir!(), "host_app_test_storage")]]
