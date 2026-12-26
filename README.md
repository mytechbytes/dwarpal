# Dwarpal

Identity, workspaces (tenants), roles and data isolation for Phoenix 1.8 apps.
Dwarpal owns who the user is, which workspace they are in and what they may
do. Each app keeps its own business logic.

Website: <https://dwarpal.mytechbytes.in>

Workspaces are optional. An app where data belongs to a person can use only the
accounts, sign-in and audit (`tenancy: :none`), and add workspaces later
without losing data. See [Choosing how your app uses workspaces](guides/tenancy.md).

## Install

In a Phoenix 1.8 app that uses Ecto and Swoosh:

```bash
mix archive.install hex igniter_new   # once per machine
mix igniter.install dwarpal
mix ecto.migrate
```

Or, without the archive, add `{:dwarpal, "~> 2.0"}` and
`{:igniter, "~> 0.6", only: [:dev], runtime: false}` to your deps, run
`mix deps.get`, then `mix dwarpal.install` and `mix ecto.migrate`.

For an app with no workspaces, add `--tenancy none` (or `personal`); run it
again with `--tenancy workspaces` when you need them.

The installer shows a diff before it writes anything. It sets `config :dwarpal`,
copies the migrations, patches your router, copies the screens and the font,
and points `assets/css/app.css` at the new theme (dropping Phoenix's daisyUI
plugin). Run it
again at any time: what is already in place is left alone. Dwarpal replaces
`mix phx.gen.auth`, so remove that code first.

Without Igniter, run the steps one by one:

```bash
mix dwarpal.gen.migrations   # database tables
mix dwarpal.gen.ui           # screens, components, translations, emails
```

then add `import MyAppWeb.DwarpalRouter` and `dwarpal_routes()` to your router
(see the comments in `lib/my_app_web/dwarpal_router.ex`).

Then wire up the styling, which the screens need (`mix dwarpal.install` does
this for you): in `assets/css/app.css`, delete Phoenix's daisyUI `@plugin`
blocks and add `@import "./theme.css";` right after the Tailwind import. Without
it the screens pick up daisyUI's colours and the brand panel has no background.

## Screens

`mix dwarpal.gen.ui` copies sign in, register, magic link, password reset,
email verification, the workspace picker, workspace settings, members,
invitations, roles, apps, your sessions and your profile into your app. After
that the code is yours. A file that already exists is never overwritten unless
you pass `--force`; `--only screens,components,gettext,emails` limits what is
copied.

- **Components:** button, input, select, checkbox, dialog, dropdown menu,
  toast, table, badge, avatar, card and tabs, with dark mode.
- **Theming:** plain Tailwind v4, no component library. Every colour, radius,
  shadow and the font (Inter first, then system fonts) is a token in
  `assets/css/theme.css`; change a token and every screen follows, in light and
  dark themes.
- **Languages:** English and Hindi through Gettext. Add a language with
  `mix gettext.merge priv/gettext --locale xx`, and list it under
  `config :dwarpal, profile: [locales: [...]]`. The Hindi text is a first
  draft: have a native speaker review it before you ship.
- **Accessibility:** every screen is checked with axe-core in light and dark
  themes, in both languages, on every change (`scripts/a11y`).
- **Emails:** set `config :dwarpal, email: [templates: MyApp.Emails]` to your
  own copy of the wording (`Dwarpal.Email.Templates`), with an optional HTML
  body.

## Sample apps

Each is a new Phoenix app with Dwarpal installed and one small feature of its
own. They are in the repository, not in the Hex package.

| App | Tenancy | Shows |
|---|---|---|
| [`examples/guestbook`](https://github.com/mytechbytes/dwarpal/tree/main/examples/guestbook) | `:none` | Sign-in and accounts, no workspaces |
| [`examples/notes`](https://github.com/mytechbytes/dwarpal/tree/main/examples/notes) | `:personal` | Private data in each user's own workspace |
| [`examples/team_tasks`](https://github.com/mytechbytes/dwarpal/tree/main/examples/team_tasks) | `:workspaces` | Shared workspaces, roles and permissions |

[`examples/host_app`](https://github.com/mytechbytes/dwarpal/tree/main/examples/host_app) is the full app the screens are built in.

## Development

Requirements: Elixir 1.15+, Docker.

```bash
docker compose up -d   # Postgres 18 on localhost:5433
mix deps.get
mix test               # creates the test database if needed
mix coveralls          # fails below 90% line coverage
```

The screens come from `examples/host_app`, which is built and tested like any
Phoenix app. After you change a screen or a translation there, refresh the
templates the generator copies from:

```bash
mix run --no-start scripts/sync_ui.exs
```

`mix test` fails while they are out of date, and
`scripts/verify_generated_ui.sh` regenerates the screens into a renamed copy of
the sample app and runs its tests.

The test database connection can be changed with `DWARPAL_DB_HOST`,
`DWARPAL_DB_PORT`, `DWARPAL_DB_USER` and `DWARPAL_DB_PASSWORD`.

## Configuration

All behaviour is set under `config :dwarpal` and validated at boot. See
`Dwarpal.Config` for every option and its default. Secrets (such as OAuth
client secrets) go in `config/runtime.exs`, never in compiled config.

## Guides

- [Getting started](guides/getting-started.md) and [choosing tenancy](guides/tenancy.md)
- [Feature reference](guides/features.md): every feature, how to turn it on, and its functions
- [Extending users and workspaces](guides/extending.md): your own fields, via a metadata map or a table of your own
- [Mix tasks](guides/mix-tasks.md), [upgrading](guides/upgrading.md) and [testing](guides/testing.md)

## Licence

MIT
