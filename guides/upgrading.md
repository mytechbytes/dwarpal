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

## Screens belong to your app too

`mix dwarpal.gen.ui` never overwrites a file you have. After an upgrade, run it
with `--force` into a clean branch and compare with `git diff`, or copy the
changes you want by hand. The changelog lists which screens changed.

## Configuration

Configuration is validated at boot, so a removed or renamed option fails with a
message naming the key. New options have defaults that keep today's behaviour.

## Releases

Version 0.x may change anything between minor versions, and the changelog says
so. From 1.0, breaking changes only come in a major version.
