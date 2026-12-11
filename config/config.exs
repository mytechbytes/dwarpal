import Config

# Dwarpal is a library: host apps own their config. The library's own test
# suite is configured in config/test.exs.
import_config "#{config_env()}.exs"
