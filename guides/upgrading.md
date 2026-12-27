# Upgrading

Dwarpal follows [semantic versioning](https://semver.org). Each release's
changes and anything you must do are in the changelog; this page explains how
upgrades work.

## Checklist

For every upgrade:

1. Read the release's **Upgrade notes** in the changelog.
2. `mix deps.update dwarpal` (for a new major version, change the requirement in
   `mix.exs` first).
3. `mix dwarpal.gen.migrations`, then `mix ecto.migrate`.
4. With copied screens: `mix dwarpal.gen.ui --dry-run` shows what changed; copy
   what you want. Compare the screens you ejected with the changelog.
5. `mix gettext.extract --merge` if you copied screens or emails.
6. `mix dwarpal.doctor`, and your tests.

### 2.x to 3.0

| What | Do |
|---|---|
| Migrations | Two new: `users_two_factor_guard` and, with workspaces, `workspace_sso_checks`. Run them before the new code serves requests. |
| Version requirement | `{:dwarpal, "~> 3.0"}` |
| New settings, all optional | `brand:`, `web:`, `departments:`, `plans:`, `previous_encryption_keys:`, `email: [html:]`, `tokens:` two-factor and passkey lifetimes |
| Changed behaviour | Personal API token scopes are enforced by default; emails carry HTML. The changelog lists the rest. |
| New email kinds | None |
| Routes | Copied routers keep working. New screens, such as the admin area and the workspace inbox, need their routes: see the changelog. |

## Migrations belong to your app

Dwarpal never runs its own migrations. `mix dwarpal.gen.migrations` copies them
into your app, where they run as yours, so you can read, review and order them
with the rest of your schema. After upgrading Dwarpal:

```bash
mix deps.update dwarpal
mix dwarpal.gen.migrations   # copies only the new ones; copied ones are skipped
mix ecto.migrate
```

A copied migration is never edited by a later release: fixes arrive as new
migrations. (The one exception is the 0.2 split of the identity and workspace
tables. The two migrations that changed keep their names and give the same
tables, and a new migration adds the foreign keys only if they are missing, so
an app that copied 0.1.0 needs to do nothing special.)

## Adding workspaces to an app that has none

An app can start with `--tenancy none` (sign-in and accounts) and add workspaces
when it needs them. Nothing is reset: the same database, the same users.

1. Run the installer again with the mode you want:

   ```bash
   mix dwarpal.install --tenancy workspaces     # or: personal
   ```

   It copies the migrations that are missing, with timestamps after the ones you
   already have, changes `dwarpal_routes(:none)` to the right call, adds the
   workspace screens (for `workspaces`), and sets `tenancy:` in `config.exs`.
   Your own files are not overwritten.

2. `mix ecto.migrate`.

3. Give the users you already have a personal workspace (only needed with
   `personal`, or with `workspaces` and `personal_workspace: true`):

   ```bash
   mix dwarpal.tenancy.backfill --dry-run   # count what it would do
   mix dwarpal.tenancy.backfill
   ```

   Only people with a verified email get one, and it can be run again. Others
   get theirs when they verify.

4. Move your own tables from users to workspaces. In a migration:

   ```elixir
   def up, do: Dwarpal.Migration.adopt_table(:notes)
   def down, do: Dwarpal.Migration.unadopt_table(:notes)
   ```

   It adds `workspace_id`, fills it from each row's owner's personal workspace,
   makes it required, indexes it and turns on row-level security. If an owner
   has no personal workspace yet, the migration stops, says how many rows, and
   changes nothing, so run the backfill first. It keeps `user_id`; drop it in a
   later migration when nothing reads it. For a very large table, add the
   column and fill it in one migration and make it required in another, so each
   lock is short.

5. In personal mode use `fetch_current_workspace` (see
   [Workspaces](workspaces.md#finding-the-workspace-some-other-way)) on the
   routes that need the workspace.

Going the other way, from workspaces back to `none`, is not automated: the
installer refuses, because it would leave tables, screens and routes that
nothing reads. Remove them yourself and set `tenancy: :none`.

## Departments

[Departments](departments.md) are off until you switch them on. To add them to
an app with workspaces:

1. **Check your Postgres version.** Departments need Postgres 15 or later: a
   manager who leaves the workspace is cleared with `ON DELETE SET NULL
   (column)`, which older versions do not support. The migration fails on an
   older server. Nothing else in Dwarpal needs 15.

2. Switch them on, `config :dwarpal, departments: [enabled: true]`, then add
   their tables:

   ```bash
   mix dwarpal.gen.migrations --departments
   mix ecto.migrate
   ```

   One migration adds a unique index on `(workspace_id, id)` to
   `dwarpal_memberships` and a nullable `manager_membership_id` column. Building
   the index locks that table for writes while it runs, which for the usual size
   of a memberships table is a moment. If yours is very large, run it in a quiet
   period.

3. Give the roles that should manage them the `departments:manage` permission
   (the owner already has it).

With `tenancy: :none` or `:personal` there is nothing to add.

An app that copied departments with `mix dwarpal.gen.departments` keeps its copy,
which upgrades do not touch. See the changelog's upgrade notes to move to the
package's.

## Screens you copied

The package's own screens are upgraded with it. For the ones in your app,
`mix dwarpal.gen.ui` never changes a file behind your back. After an upgrade,
re-run it: each screen whose template changed is shown as a diff against your
copy, and you choose per file whether to take the new version. To review
everything at once instead, run it with `--force` into a clean branch and
compare with `git diff`. The changelog lists which screens changed.

## Configuration

Configuration is validated at boot, so a removed or renamed option fails with a
message naming the key. New options have defaults that keep today's behaviour.

## Releases

Version 0.x may change anything between minor versions, and the changelog says
so. From 1.0, breaking changes only come in a major version.
