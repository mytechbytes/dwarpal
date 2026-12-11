#!/usr/bin/env bash
# Proves an app can start without workspaces and add them later.
#
# Makes a fresh Phoenix app, installs Dwarpal into it with `--tenancy none`
# (sign-in and accounts only), compiles and tests it, then runs the installer
# again with `--tenancy workspaces` and checks that the workspace tables,
# routes and screens arrive and the app still compiles and passes its tests.
#
#     scripts/verify_tenancy_upgrade.sh
#
# Needs the `phx_new` archive (`mix archive.install hex phx_new`) and Postgres
# (DWARPAL_DB_HOST / DWARPAL_DB_PORT, as for the sample app).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
app=upgrader

db_host="${DWARPAL_DB_HOST:-localhost}"
db_port="${DWARPAL_DB_PORT:-5433}"

cleanup() {
  (cd "$work/$app" && MIX_ENV=test mix ecto.drop --quiet >/dev/null 2>&1) || true
  rm -rf "$work"
}
trap cleanup EXIT

cd "$work"
mix phx.new "$app" --no-install --no-dashboard >/dev/null
cd "$app"

# The database the sample app uses.
for env in dev test; do
  sed -i.bak "s#hostname: \"localhost\",#hostname: \"$db_host\", port: $db_port,#" config/$env.exs
  rm -f config/$env.exs.bak
done

# Dwarpal from this checkout, and Igniter for the installer.
sed -i.bak 's#{:phoenix, "~> \([^"]*\)"}#{:phoenix, "~> \1"},\n      {:dwarpal, path: "'"$root"'"},\n      {:igniter, "~> 0.6", only: [:dev, :test]}#' mix.exs
rm -f mix.exs.bak
mix deps.get >/dev/null

routes() { MIX_ENV=test mix phx.routes 2>/dev/null; }
migrations() { ls priv/repo/migrations | grep -c dwarpal || true; }

echo "== 1. Install with --tenancy none"
mix dwarpal.install --tenancy none --yes >/dev/null
mix compile --warnings-as-errors
count_none="$(migrations)"
routes | grep -q "/users/log-in" || { echo "no sign-in route"; exit 1; }
if routes | grep -q "/w/:slug"; then echo "workspace routes in a no-tenancy app"; exit 1; fi
mix test
echo "   identity migrations: $count_none"

echo "== 2. Run the installer again: nothing changes"
before="$(find lib config priv/repo/migrations -type f | sort | xargs cksum)"
mix dwarpal.install --tenancy none --yes >/dev/null
after="$(find lib config priv/repo/migrations -type f | sort | xargs cksum)"
[ "$before" = "$after" ] || { echo "second run changed files"; diff <(echo "$before") <(echo "$after"); exit 1; }

echo "== 3. Add workspaces"
mix dwarpal.install --tenancy workspaces --yes >/dev/null
mix compile --warnings-as-errors
count_ws="$(migrations)"
[ "$count_ws" -gt "$count_none" ] || { echo "no migrations were added"; exit 1; }
routes | grep -q "/w/:slug" || { echo "workspace routes are missing"; exit 1; }
grep -q "dwarpal_routes()" lib/*_web/router.ex || { echo "router call not changed"; exit 1; }
grep -q "tenancy: :workspaces" config/config.exs || { echo "config not changed"; exit 1; }
[ -e lib/${app}_web/live/workspace_live ] || { echo "workspace screens are missing"; exit 1; }
mix test
echo "   migrations: $count_none -> $count_ws"

echo "== 4. The backfill task runs"
MIX_ENV=test mix dwarpal.tenancy.backfill --dry-run

echo "== 5. Going back down is refused"
# Igniter reports an issue and writes nothing; it does not fail the command.
before="$(find lib config priv/repo/migrations -type f | sort | xargs cksum)"
out="$(mix dwarpal.install --tenancy none --yes 2>&1)"
after="$(find lib config priv/repo/migrations -type f | sort | xargs cksum)"
echo "$out" | grep -q "only adds workspaces" || { echo "no explanation was given"; exit 1; }
[ "$before" = "$after" ] || { echo "the installer changed files when going down"; exit 1; }
grep -q "tenancy: :workspaces" config/config.exs || { echo "tenancy was changed"; exit 1; }

echo "An app that started with no workspaces can add them."
