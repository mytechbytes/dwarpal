# Team Tasks

A sample app for Dwarpal with `tenancy: :workspaces`.

Teams share a task list per workspace. Roles decide who may read, add and delete, and each workspace can switch the Tasks app off.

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
confirmation link at http://localhost:4000/dev/mailbox. Then create a workspace and open **Tasks**.

```bash
mix test
```

## How it was made

`mix phx.new`, then `mix dwarpal.install --tenancy workspaces`. The rest
is one feature of its own, the best place to start reading:

- `lib/team_tasks/` - the context and schema
- `lib/team_tasks_web/live/` - the page
- `priv/repo/migrations/` - its table
