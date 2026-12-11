import Config

# The test database is configured in test/test_helper.exs, so nothing but
# Dwarpal's own options appears under :dwarpal (it is validated at boot).
config :dwarpal,
  repo: Dwarpal.TestRepo,
  endpoint: Dwarpal.TestEndpoint,
  mailer: Dwarpal.TestMailer,
  email: [from: {"Dwarpal Test", "no-reply@example.com"}],
  # Cheap hashing keeps the suite fast.
  sign_in: [password: [min_length: 12]]

config :argon2_elixir, t_cost: 1, m_cost: 8

# Dwarpal only builds emails; it makes no HTTP calls, so no Swoosh API client.
config :swoosh, :api_client, false

config :logger, level: :warning
