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

# Delete what the generator writes, then write it again.
rm -f priv/gettext/default.pot priv/gettext/en/LC_MESSAGES/default.po \
  priv/gettext/hi/LC_MESSAGES/default.po priv/gettext/hi/LC_MESSAGES/errors.po
rm -f lib/shop_web/dwarpal_router.ex lib/shop_web/components/ui_components.ex \
  lib/shop_web/components/auth_components.ex
rm -rf lib/shop_web/live/user_live lib/shop_web/live/workspace_live
rm -f lib/shop_web/controllers/invitation_controller.ex \
  lib/shop_web/controllers/invitation_html.ex \
  lib/shop_web/controllers/user_oauth_controller.ex \
  lib/shop_web/controllers/user_session_controller.ex \
  lib/shop_web/controllers/user_settings_controller.ex
rm -rf lib/shop_web/controllers/invitation_html
# The layout and the home page are generated only when asked for.
rm -f lib/shop_web/components/layouts.ex lib/shop_web/components/layouts/root.html.heex \
  lib/shop_web/controllers/page_html/home.html.heex priv/static/images/logo.webp \
  priv/static/images/logo-mark.webp

mix deps.get >/dev/null
mix dwarpal.gen.ui --app Shop --web ShopWeb --only screens,components,gettext
mix dwarpal.gen.layout --app Shop --web ShopWeb
mix dwarpal.gen.ui --app Shop --web ShopWeb --only home

mix compile --warnings-as-errors
mix test
echo "Generated screens compile and pass the app's tests."
