# Notes

A sample app for Dwarpal with `tenancy: :personal`.

Every account gets a workspace of its own. Your notes live in it, protected by row-level security.

## Run it

Needs PostgreSQL on port 5433 (set `DWARPAL_DB_HOST` / `DWARPAL_DB_PORT` to change that).

```bash
mix setup
```

```bash
mix phx.server
```

Open http://localhost:4000 and sign in as the demo account that `mix setup`
creates (see `priv/repo/seeds.exs`), or register your own and follow the
confirmation link at http://localhost:4000/dev/mailbox. Then open **Notes**.

```bash
mix test
```

## How it was made

`mix phx.new`, then `mix dwarpal.install --tenancy personal`. The rest
is one feature of its own, the best place to start reading:

- `lib/notes/` - the context and schema
- `lib/notes_web/live/` - the page
- `priv/repo/migrations/` - its table
