# Getting started

Dwarpal gives a Phoenix 1.8 app sign-in, workspaces (tenants), roles and
database-level data isolation. It owns who the user is, which workspace they
are in and what they may do. Your app keeps its own business data and rules.

## What you need

- Elixir 1.15 or later and Phoenix 1.8 with LiveView.
- Ecto with Postgres. Dwarpal uses UUID primary keys, `citext` and row-level
  security, so Postgres is required. (Version 15 or later is needed only if you
  add [departments](departments.md).)
- A Swoosh mailer, for sign-in links, password resets and invitations.

## Install

With [Igniter](https://hexdocs.pm/igniter):

```bash
mix archive.install hex igniter_new   # once per machine
mix igniter.install dwarpal
mix ecto.migrate
```

Without the archive, add `{:dwarpal, "~> 4.4"}` and
`{:igniter, "~> 0.6", only: [:dev], runtime: false}` to your deps, run
`mix deps.get`, then `mix dwarpal.install` and `mix ecto.migrate`.

The installer shows a diff of everything it changes and asks before writing.
It:

- sets `config :dwarpal` (`repo`, `endpoint`, `mailer`, `pubsub`, `email`),
  keeping any value you already set;
- copies the migrations into `priv/repo/migrations`;
- patches your router: three imports, `plug :fetch_current_scope_for_user` and
  `plug Dwarpal.Locale` in the `:browser` pipeline, and `dwarpal_routes()`
  before your first scope;
- serves the screens from the package, so none is copied (see
  [Screens and translations](screens-and-translations.md) to change them), and
  copies the theme, fonts and logos;
- patches `assets/css/app.css`: it drops Phoenix's daisyUI `@plugin` blocks and
  adds `@import "./theme.css";` after the Tailwind import, so the screens take
  their colours from the theme, with an `@source` line for the package's classes;
- adds the package's LiveView hooks to `assets/js/app.js` and the sidebar's
  script to your root layout.

Running it again changes nothing that is already in place.

If your app has no workspaces, only people who sign in, add `--tenancy none`
(`mix igniter.install dwarpal --tenancy none`). You get the identity tables
and screens, `dwarpal_routes(:none)` and `config :dwarpal, tenancy: :none`.
Run the installer again with `--tenancy workspaces` when you need workspaces
(see [Upgrading](upgrading.md#adding-workspaces-to-an-app-that-has-none) for
the backfill and moving your own tables).
The mode is kept in config, so the generators use it when you do not pass
`--tenancy`. See `Dwarpal.Tenancy` for what each mode changes.

Dwarpal replaces `mix phx.gen.auth`. If your app already has the code that
generator writes, remove it first: both define `fetch_current_scope_for_user`
and the router would not compile.

### Without Igniter

```bash
mix dwarpal.gen.migrations       # database tables, owned by your app afterwards
mix dwarpal.gen.ui --only assets # theme, fonts and logos
```

Then add the configuration below, `web: [gettext: MyAppWeb.Gettext]` with it,
and in your router:

```elixir
import Dwarpal.Auth
import Dwarpal.Workspaces.Plugs
import Dwarpal.Web.Router

pipeline :browser do
  # ...
  plug :fetch_current_scope_for_user
  plug Dwarpal.Locale
end

dwarpal_routes()
```

The API token routes need an `:api_authenticated` pipeline with
`plug :fetch_api_token` and `plug :require_authenticated_api`.

In `assets/css/app.css`, delete Phoenix's daisyUI `@plugin` blocks and add,
right after the Tailwind import:

```css
@import "./theme.css";
@source "../../deps/dwarpal/lib/dwarpal/web";
```

In `assets/js/app.js`, add the package's hooks:

```js
import {hooks as dwarpalHooks} from "phoenix-colocated/dwarpal"
// ...
hooks: {...colocatedHooks, ...dwarpalHooks},
```

The sidebar keeps its collapsed state with a script in the page's `<head>`: copy
the one that mentions `dwarpal:sidebar` from
`deps/dwarpal/priv/templates/ui/web/components/layouts/root.html.heex`.

## Configure

Everything is set under `config :dwarpal` and checked once at boot. A wrong key
or value stops startup with a message naming it. `Dwarpal.Config` lists every
option with its default.

```elixir
# config/config.exs
config :dwarpal,
  repo: MyApp.Repo,
  endpoint: MyAppWeb.Endpoint,
  mailer: MyApp.Mailer,
  pubsub: MyApp.PubSub,
  email: [from: {"MyApp", "no-reply@example.com"}],
  roles: [
    owner: :all,
    admin: ["members:manage", "settings:edit"],
    member: []
  ]
```

Secrets, such as OAuth client secrets and S3 keys, go in `config/runtime.exs`.
Dwarpal never reads them at compile time.

## The three rules

1. **Pass the scope.** Every request has a `current_scope` (`Dwarpal.Scope`)
   holding the user, workspace, membership and permissions. Pass it to your
   contexts and never reach for the user or workspace some other way.
2. **Filter by workspace.** Query tenant data through
   `Dwarpal.Query.scoped/2` and open a `Dwarpal.Tenant.transaction/2`, so the
   database enforces isolation even if a filter is forgotten.
3. **Check permissions at the edge.** Guard routes with the plugs and hooks, and
   check inside contexts with `Dwarpal.authorize!/2`. Hiding a button is only a
   convenience.

```elixir
def list_invoices(%Dwarpal.Scope{} = scope) do
  Dwarpal.authorize!(scope, "invoice:read")

  {:ok, invoices} =
    Dwarpal.Tenant.transaction(scope, fn ->
      Invoice |> Dwarpal.Query.scoped(scope) |> Repo.all()
    end)

  invoices
end
```

The guides that follow cover each area:

- [Identity and sign-in](identity.md)
- [Workspaces and data isolation](workspaces.md)
- [Roles, members and invitations](roles-and-members.md)
- [Apps](apps.md)
- [Files](files.md)
- [Security and audit](security-and-audit.md)
- [Screens and translations](screens-and-translations.md)
- [Testing](testing.md)
- [Upgrading](upgrading.md)
