import Config

# The test database is configured in test/test_helper.exs, so nothing but
# Dwarpal's own options appears under :dwarpal (it is validated at boot).
config :dwarpal, repo: Dwarpal.TestRepo

config :logger, level: :warning
