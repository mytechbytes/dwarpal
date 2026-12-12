# Upgrading

Dwarpal follows [semantic versioning](https://semver.org). Each release's
changes and anything you must do are in the changelog; this page explains how
upgrades work.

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

## Screens belong to your app too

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
