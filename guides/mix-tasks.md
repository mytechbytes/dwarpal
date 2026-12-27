# Mix tasks

Every task Dwarpal ships. All are run from your app.

| Task | Use it to | Touches the database |
|---|---|---|
| `mix dwarpal.install` | add Dwarpal to a Phoenix app (needs Igniter) | no |
| `mix dwarpal.gen.migrations` | copy Dwarpal's migrations into your app | no |
| `mix dwarpal.gen.ui` | copy the screens, components, translations and emails | no |
| `mix dwarpal.gen.layout` | replace your application layout with Dwarpal's | no |
| `mix dwarpal.gen.departments` | copy departments into your app as source you own | no |
| `mix dwarpal.config.check` | print the configuration Dwarpal is running with | reads |
| `mix dwarpal.settings` | list, set and unset runtime settings | yes |
| `mix dwarpal.service_token` | create, list and revoke service tokens | yes |
| `mix dwarpal.tenancy.backfill` | give existing users a personal workspace | yes |

## mix dwarpal.install

```bash
mix igniter.install dwarpal                       # needs: mix archive.install hex igniter_new
mix dwarpal.install                               # when dwarpal and igniter are already deps
mix dwarpal.install --tenancy none|personal|workspaces
mix dwarpal.install --no-ui                       # skip the screens and the CSS change
mix dwarpal.install --layout --home               # answer the two questions: replace the layout and the default home page
mix dwarpal.install --no-layout --no-home         # ...or decline them
mix dwarpal.install --departments                 # copy departments in as source (shared workspaces only)
```

At a terminal it asks what your app needs, one question at a time: tenants or
not (no tenants, and it asks nothing about them), then shared or personal
workspaces, then, for shared workspaces, departments, the application layout and
the home page. Every answer has a flag, `--yes` takes the defaults (which change
no file you have), and answers are remembered in your config and files so a later
run does not ask again. It also adds Igniter to your dev dependencies when it is
missing.

It writes the config (`repo`, `endpoint`, `mailer`, `tenancy`), copies the
migrations, adds `dwarpal_routes/1` and the plugs to the router, copies the
screens, imports the components, patches `assets/css/app.css` (removes
Phoenix's daisyUI plugin, imports `theme.css`) and puts the impersonation banner
at the top of `Layouts.app/1`. It copies the logo (`priv/static/images/logo.webp`, `logo-mark.webp`) when those files are missing, adds a short introduction home page when your app has none, and asks before replacing Phoenix's default home page or your application layout. Running it again is safe: it creates only what is missing and never replaces a
file you have. It ends with a list of what to do next.

## mix dwarpal.gen.migrations

```bash
mix dwarpal.gen.migrations
mix dwarpal.gen.migrations --tenancy none          # identity tables only
mix dwarpal.gen.migrations --migrations-path priv/repo/migrations
```

Run it again after every upgrade: it copies only what is new, with timestamps
after the ones you already have. Then `mix ecto.migrate`.

## mix dwarpal.gen.ui

```bash
mix dwarpal.gen.ui
mix dwarpal.gen.ui --only screens,components       # screens, components, gettext, emails
mix dwarpal.gen.ui --tenancy none
mix dwarpal.gen.ui --force                         # overwrite every changed file
```

The code is yours afterwards. On a re-run an untouched file is left alone, and a
changed one is shown as a diff and you are asked, file by file. With no terminal
(CI) an unanswered prompt keeps your file.

## mix dwarpal.gen.layout

```bash
mix dwarpal.gen.layout
mix dwarpal.gen.layout --force                     # replace without asking
```

Replaces `components/layouts.ex` and `components/layouts/root.html.heex` with the
application layout the screens are designed for: the sidebar, the header, the
theme toggle and the impersonation banner. Where a file exists and differs, it
shows a diff and asks. It is `mix dwarpal.gen.ui --only layout`. See
[screens and translations](screens-and-translations.html#the-application-layout).

`mix dwarpal.gen.ui --only home` copies the short introduction home page the same way.

## mix dwarpal.gen.departments

```bash
mix dwarpal.gen.departments
mix ecto.migrate
```

Copies departments into your app as source you own: the context and schemas, four
migrations, the screens, the department parts of the members list, routes and
sidebar, and tests. Needs workspaces and, for the migrations, Postgres 15 or
later. Nothing that exists is replaced without asking (the default answer is no),
and a second run copies only what is missing. See [departments](departments.md).

## mix dwarpal.config.check

Prints the validated configuration (secrets as `***`) and every runtime setting
with its effective value and whether it is a database override. Use it to check
a deployment.

## mix dwarpal.settings

```bash
mix dwarpal.settings                               # list every key
mix dwarpal.settings set audit.store_ip false
mix dwarpal.settings set lockout.max_attempts 10
mix dwarpal.settings unset audit.store_ip          # back to the config default
```

Booleans take `true` or `false`, integers a positive number. A wrong type or an
unknown key is refused.

## mix dwarpal.service_token

```bash
mix dwarpal.service_token create worker --scopes reports:read,reports:write --expires-in-days 90
mix dwarpal.service_token list
mix dwarpal.service_token revoke <id>
```

`create` prints the token **once**. It needs `token_signing_secret` and
`service_tokens: [enabled: true]`.

## mix dwarpal.tenancy.backfill

```bash
mix dwarpal.tenancy.backfill --dry-run
mix dwarpal.tenancy.backfill --batch-size 200
```

Gives each user with a verified email and no workspace a personal workspace; safe
to run again. Run it once after turning workspaces on for an app that already
has users. Then move your own tables with `Dwarpal.Migration.adopt_table/2`; see
[upgrading](upgrading.html#adding-workspaces-to-an-app-that-has-none).

## mix dwarpal.doctor

Checks a running app: migrations copied and run, the database role, row-level
security on every table with a `workspace_id`, the encryption key and the
secrets stored under it, the client address plug and the mailer. It changes
nothing and ends with an error when a check fails.

## mix dwarpal.encryption.rotate

Moves stored secrets to the current `encryption_key`; see
[Security and audit](security-and-audit.md#changing-the-encryption-key).
