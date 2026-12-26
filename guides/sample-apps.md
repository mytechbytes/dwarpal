# Sample apps

Three small apps, one for each tenancy mode. Each is a new Phoenix app with
Dwarpal installed and one feature of its own, so you can see exactly what you
write yourself. They are in the repository, not in the Hex package.

| App | Tenancy | Rows belong to | What to read |
|---|---|---|---|
| [guestbook](https://github.com/mytechbytes/dwarpal/tree/main/examples/guestbook) | `:none` | a user | `lib/guestbook/entries.ex` |
| [notes](https://github.com/mytechbytes/dwarpal/tree/main/examples/notes) | `:personal` | the user's own workspace | `lib/notes/notebook.ex` |
| [team_tasks](https://github.com/mytechbytes/dwarpal/tree/main/examples/team_tasks) | `:workspaces` | a shared workspace | `lib/team_tasks/tasks.ex` |

## Run one

They need PostgreSQL on port 5433 (`DWARPAL_DB_HOST` and `DWARPAL_DB_PORT`
change that).

```bash
cd examples/team_tasks
mix setup
mix phx.server
```

`mix setup` creates a demo account for development; its email and password are
in `priv/repo/seeds.exs`.

## Which mode is yours?

- **No sharing and no per-user isolation needed:** `:none`. A row has a
  `user_id`, and your queries filter by it.
- **Every user has private data, and you want the database to keep it apart:**
  `:personal`. You can move to shared workspaces later without moving rows.
- **People work together:** `:workspaces`.

See [Tenancy](tenancy.md). To build the team feature step by step, follow the
[tutorial](tutorial.md).

The samples connect to Postgres as a superuser, which skips row-level security.
Their isolation comes from `Dwarpal.Query.scoped/2`. In production, connect as a
plain role so the database enforces it too; see [Workspaces](workspaces.md).
