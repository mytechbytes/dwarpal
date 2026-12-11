# Dwarpal

Identity, workspaces (tenants), roles and data isolation for Phoenix 1.8 apps.
Dwarpal owns who the user is, which workspace they are in and what they may
do. Each app keeps its own business logic.

> Status: early development (Phase 0, foundation). Not yet published to Hex.

## Development

Requirements: Elixir 1.15+, Docker.

```bash
docker compose up -d   # Postgres 18 on localhost:5433
mix deps.get
mix test               # creates the test database if needed
mix coveralls          # fails below 90% line coverage
```

The test database connection can be changed with `DWARPAL_DB_HOST`,
`DWARPAL_DB_PORT`, `DWARPAL_DB_USER` and `DWARPAL_DB_PASSWORD`.

## Configuration

All behaviour is set under `config :dwarpal` and validated at boot. See
`Dwarpal.Config` for every option and its default. Secrets (such as OAuth
client secrets) go in `config/runtime.exs`, never in compiled config.

## Licence

MIT
