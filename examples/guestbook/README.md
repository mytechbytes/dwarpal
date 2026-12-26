# Guestbook

A sample app for Dwarpal with `tenancy: :none`.

Sign-in and accounts only. Anyone signed in can leave a message, and delete their own.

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
confirmation link at http://localhost:4000/dev/mailbox. Then open **Guestbook**.

```bash
mix test
```

## How it was made

`mix phx.new`, then `mix dwarpal.install --tenancy none`. The rest
is one feature of its own, the best place to start reading:

- `lib/guestbook/` - the context and schema
- `lib/guestbook_web/live/` - the page
- `priv/repo/migrations/` - its table
