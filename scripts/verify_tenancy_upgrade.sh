#!/usr/bin/env bash
# Proves an app can start without workspaces and add them later, on the
# package's screens, and then copy the ones it wants to change.
#
# Makes a fresh Phoenix app, installs Dwarpal into it with `--tenancy none`
# (sign-in and accounts only), compiles and tests it, then runs the installer
# again with `--tenancy workspaces` and checks that the workspace tables and
# routes arrive and the app still compiles and passes its tests. No screen is
# copied until `mix dwarpal.eject` asks for one.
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

# A page the app serves from the package, inside its own root layout.
mkdir -p test
cat > test/package_screens_test.exs <<'EOF'
defmodule PackageScreensTest do
  use UpgraderWeb.ConnCase

  test "the sign-in pages render", %{conn: conn} do
    for path <- ["/users/log-in", "/users/register"] do
      html = conn |> get(path) |> html_response(200)
      assert html =~ "dwarpal:sidebar"
      assert html =~ "user"
    end
  end
end
EOF

no_copies() {
  if [ -e lib/${app}_web/dwarpal_router.ex ] || [ -e lib/${app}_web/live ]; then
    echo "screens were copied"
    exit 1
  fi
}

echo "== 1. Install with --tenancy none"
mix dwarpal.install --tenancy none --yes >/dev/null
mix compile --warnings-as-errors
count_none="$(migrations)"
routes | grep -q "/users/log-in" || { echo "no sign-in route"; exit 1; }
if routes | grep -q "/w/:slug"; then echo "workspace routes in a no-tenancy app"; exit 1; fi
no_copies
mix test
echo "   identity migrations: $count_none"

echo "== 2. Run the installer again: nothing changes"
before="$(find lib config priv/repo/migrations -type f | sort | xargs cksum)"
mix dwarpal.install --tenancy none --yes >/dev/null
after="$(find lib config priv/repo/migrations -type f | sort | xargs cksum)"
[ "$before" = "$after" ] || { echo "second run changed files"; diff <(echo "$before") <(echo "$after"); exit 1; }

echo "== 3. Add workspaces"
mix dwarpal.install --tenancy workspaces --departments --yes >/dev/null
mix compile --warnings-as-errors
count_ws="$(migrations)"
[ "$count_ws" -gt "$count_none" ] || { echo "no migrations were added"; exit 1; }
routes | grep -q "/w/:slug" || { echo "workspace routes are missing"; exit 1; }
grep -q "dwarpal_routes()" lib/*_web/router.ex || { echo "router call not changed"; exit 1; }
grep -q "tenancy: :workspaces" config/config.exs || { echo "config not changed"; exit 1; }
routes | grep -q "/w/:slug/departments" || { echo "department routes are missing"; exit 1; }
no_copies
mix test
echo "   migrations: $count_none -> $count_ws"

echo "== 4. The backfill task runs"
MIX_ENV=test mix dwarpal.tenancy.backfill --dry-run

echo "== 5. The assets build with the package's styles and hooks"
# The build tools the sample app has, so that nothing is downloaded here.
if ls -d "$root"/examples/host_app/_build/tailwind-* "$root"/examples/host_app/_build/esbuild-* >/dev/null 2>&1; then
  mkdir -p _build
  cp "$root"/examples/host_app/_build/tailwind-* "$root"/examples/host_app/_build/esbuild-* _build/
  mix compile >/dev/null
  mix tailwind $app >/dev/null
  mix esbuild $app >/dev/null
  grep -q "rounded-card" priv/static/assets/css/app.css || { echo "the package's classes are not built"; exit 1; }
else
  echo "   skipped: build examples/host_app's assets once to have the tools"
fi

echo "== 6. Copy screens to change them"
mix dwarpal.eject workspace_members user_login invitation >/dev/null
mix format >/dev/null
mix compile --warnings-as-errors
routes | grep -q "UpgraderWeb.WorkspaceLive.Members" || { echo "the copy is not routed"; exit 1; }
mix test

echo "== 7. Copy the departments source"
mix dwarpal.gen.departments >/dev/null
mix format >/dev/null
mix compile --warnings-as-errors
routes | grep -q "UpgraderWeb.WorkspaceLive.Departments" || { echo "the department screens are not routed"; exit 1; }
mix test

echo "== 8. Going back down is refused"
# Igniter reports an issue and writes nothing; it does not fail the command.
before="$(find lib config priv/repo/migrations -type f | sort | xargs cksum)"
out="$(mix dwarpal.install --tenancy none --yes 2>&1)"
after="$(find lib config priv/repo/migrations -type f | sort | xargs cksum)"
echo "$out" | grep -q "only adds workspaces" || { echo "no explanation was given"; exit 1; }
[ "$before" = "$after" ] || { echo "the installer changed files when going down"; exit 1; }
grep -q "tenancy: :workspaces" config/config.exs || { echo "tenancy was changed"; exit 1; }

echo "An app that started with no workspaces can add them."
