#!/usr/bin/env bash
# Everything CI runs, so that a change which would fail there fails before it is
# committed. Run it as `mix precommit`.
#
# Needs the test database (DWARPAL_DB_HOST, DWARPAL_DB_PORT), the phx_new
# archive, and Node for the accessibility check, which serves the sample app on
# A11Y_PORT (4455 unless set).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

# What the caller's shell or `mix` exported would change what the apps below do.
unset MIX_ENV PORT PHX_SERVER PHX_HOST

step() { printf '\n== %s\n' "$*"; }

work="$(mktemp -d)"
server=""
cleanup() {
  [ -n "$server" ] && kill "$server" 2>/dev/null
  rm -rf "$work"
}
trap cleanup EXIT

step "The package: compile, format and tests with the coverage gate"
MIX_ENV=test mix compile --warnings-as-errors
mix deps.unlock --unused
mix format
mix coveralls

step "Docs and package build"
MIX_ENV=dev mix docs --warnings-as-errors
MIX_ENV=dev mix hex.build -o "$work/package.tar"

for app in host_app guestbook notes team_tasks; do
  step "Sample app: $app"
  (
    cd "examples/$app"
    mix deps.get
    mix format
    MIX_ENV=test mix compile --warnings-as-errors
    mix test
  )
done

step "Generated screens"
scripts/verify_generated_ui.sh

step "Add workspaces to a fresh app"
scripts/verify_tenancy_upgrade.sh

step "Accessibility"
port="${A11Y_PORT:-4455}"
url="http://localhost:$port"
if curl -s -o /dev/null "$url"; then
  echo "Port $port is taken. Set A11Y_PORT to a free one." >&2
  exit 1
fi
(
  cd examples/host_app
  mix setup
  mix run priv/repo/a11y_seed.exs
)
(cd examples/host_app && PORT="$port" exec mix phx.server) >"$work/server.log" 2>&1 &
server=$!
for _ in $(seq 1 60); do
  curl -sf "$url/users/log-in" >/dev/null && break
  sleep 2
done
(
  cd scripts/a11y
  npm install --no-audit --no-fund
  npx playwright install chromium
  BASE_URL="$url" npm run check
) || {
  cat "$work/server.log"
  exit 1
}

step "All checks passed"
