#!/usr/bin/env bash
# Proves the generated screens work in an app that is not the sample app.
#
# Copies examples/host_app, renames it to "shop", deletes every file that
# `mix dwarpal.gen.ui` writes, generates them again with the new names, then
# compiles with warnings as errors and runs the app's own tests. The tests are
# the sample app's, renamed, so they exercise the generated screens.
#
#     scripts/verify_generated_ui.sh
#
# Needs the test database the sample app uses (see examples/host_app/config).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)/shop"
trap 'rm -rf "$(dirname "$work")"' EXIT

mkdir -p "$work"
rsync -a --exclude _build --exclude deps --exclude node_modules --exclude .git \
  "$root/examples/host_app/" "$work/"

cd "$work"

# Rename the app: directories first, then the names inside every file.
for dir in lib/host_app lib/host_app_web test/host_app test/host_app_web; do
  [ -e "$dir" ] && mv "$dir" "${dir/host_app/shop}"
done
for file in $(find lib test -name '*host_app*'); do
  mv "$file" "${file//host_app/shop}"
done
grep -rlE 'HostApp|host_app' --exclude-dir=_build --exclude-dir=deps . \
  | while read -r file; do
      LC_ALL=C sed -i.bak -e 's/HostAppWeb/ShopWeb/g' -e 's/HostApp/Shop/g' \
        -e 's/host_app_web/shop_web/g' -e 's/host_app/shop/g' "$file"
      rm -f "$file.bak"
    done

# Point the sample app's dependency on Dwarpal at this checkout.
sed -i.bak "s#path: \"../..\"#path: \"$root\"#" mix.exs && rm -f mix.exs.bak

# The sample app runs on the package's screens; make this one use copies, as an
# app that keeps its own would, so the generated files are what gets tested.
perl -pi -e 's/^      use Dwarpal\.Web$/      import ShopWeb.CoreComponents\n      import ShopWeb.UIComponents\n      import Dwarpal.Components/' lib/shop_web.ex
grep -q "import ShopWeb.UIComponents" lib/shop_web.ex
perl -pi -e 's/Dwarpal\.Web\.Router\b/ShopWeb.DwarpalRouter/g' lib/shop_web/router.ex test/shop_web/dwarpal_router_test.exs
grep -q "import ShopWeb.DwarpalRouter" lib/shop_web/router.ex

# Delete what the generator writes, then write it again.
rm -f priv/gettext/default.pot priv/gettext/en/LC_MESSAGES/default.po \
  priv/gettext/hi/LC_MESSAGES/default.po priv/gettext/hi/LC_MESSAGES/errors.po
# Departments are source the generator copies only when asked for.
rm -rf lib/shop/departments.ex lib/shop/departments test/shop/departments
# The layout and the home page are generated only when asked for.
rm -f lib/shop_web/components/layouts.ex lib/shop_web/components/layouts/root.html.heex \
  lib/shop_web/controllers/page_html/home.html.heex priv/static/images/logo.webp \
  priv/static/images/logo-mark.webp

mix deps.get >/dev/null
mix dwarpal.gen.ui --app Shop --web ShopWeb --only screens,components,gettext --departments </dev/null
mix dwarpal.gen.layout --app Shop --web ShopWeb </dev/null
mix dwarpal.gen.ui --app Shop --web ShopWeb --only home </dev/null

# A copy must not lean on the package's screens. The brand colour is the
# package's to draw, for copies too.
if grep -rnE "Dwarpal\.Web\.[A-SU-Z{]" lib | grep -v "<Dwarpal\.Web\.Brand\.style />"; then
  echo "A generated file still names a module of the package's screens." >&2
  exit 1
fi

mix compile --warnings-as-errors
mix test
echo "Generated screens compile and pass the app's tests, with departments."

# The same app on the package's departments: its own copy and the copied tests
# are removed, and the screens generated again, now naming Dwarpal's.
rm -rf lib/shop/departments.ex lib/shop/departments test/shop/departments
mix dwarpal.gen.ui --app Shop --web ShopWeb --only screens --force </dev/null
mix dwarpal.gen.layout --app Shop --web ShopWeb --force </dev/null

if grep -rn "Shop\.Departments" lib; then
  echo "A screen still names a copy of departments the app does not have." >&2
  exit 1
fi

mix compile --warnings-as-errors --force
mix test
echo "The app on the package's departments compiles and passes its tests too."
