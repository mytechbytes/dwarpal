#!/usr/bin/env bash
# Releases a new version: sets the number, merges develop into main, tags it and
# publishes to Hex. Run it from anywhere in the repository:
#
#   scripts/release.sh            # asks for the version, offering the next patch
#   scripts/release.sh minor      # or: major, patch, or an exact number (4.0.0)
#
# SKIP_CHECKS=1 leaves out the format, compile and test run.
# Nothing is committed or pushed until you confirm.
set -Eeuo pipefail

cd "$(git rev-parse --show-toplevel)"

# The app server settings in a developer's shell would start a server in tests.
run_mix() { env -u PHX_SERVER -u PORT mix "$@"; }

die() {
  echo "release: $*" >&2
  exit 1
}

confirm() {
  local answer
  read -r -p "$1 [y/N] " answer
  [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]]
}

## Is it safe to start?

[[ "$(git branch --show-current)" == "develop" ]] || die "switch to develop first"
[[ -z "$(git status --porcelain)" ]] || die "commit or stash your changes first"

git fetch --quiet --tags origin
git merge-base --is-ancestor origin/develop develop || die "develop is behind origin/develop; pull first"
if git show-ref --verify --quiet refs/heads/main; then
  git merge-base --is-ancestor main origin/main || die "main has commits that are not on origin/main"
fi
grep -q '^## Unreleased$' CHANGELOG.md || die "CHANGELOG.md has no '## Unreleased' section"
run_mix hex.user whoami >/dev/null 2>&1 || die "not signed in to Hex; run: mix hex.user auth"

## Which version?

current=$(sed -n 's/^  @version "\(.*\)"$/\1/p' mix.exs)
[[ "$current" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || die "cannot read @version from mix.exs"
major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[3]}

next_major="$((major + 1)).0.0"
next_minor="$major.$((minor + 1)).0"
next_patch="$major.$minor.$((patch + 1))"

choice=${1:-}
if [[ -z "$choice" ]]; then
  echo "Current version: $current"
  echo "  patch  $next_patch   fixes only"
  echo "  minor  $next_minor   new features"
  echo "  major  $next_major   breaking changes"
  read -r -p "New version [$next_patch]: " choice
fi

case "$choice" in
  "" | patch) version=$next_patch ;;
  minor) version=$next_minor ;;
  major) version=$next_major ;;
  *) version=${choice#v} ;;
esac

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "'$version' is not a version like 1.2.3"
[[ "$version" != "$current" &&
  "$(printf '%s\n%s\n' "$current" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" == "$version" ]] ||
  die "$version is not newer than $current"
git rev-parse -q --verify "refs/tags/v$version" >/dev/null && die "tag v$version already exists"

## Edit the files

files=(mix.exs CHANGELOG.md README.md guides/getting-started.md)
restore() {
  git checkout --quiet -- "${files[@]}"
  echo "Nothing was released; the version edits were undone." >&2
}
trap restore EXIT

VERSION="$version" perl -pi -e 's/^  \@version ".*"$/  \@version "$ENV{VERSION}"/' mix.exs
VERSION="$version" DATE="$(date +%F)" \
  perl -pi -e 's/^## Unreleased$/## $ENV{VERSION} ($ENV{DATE})/' CHANGELOG.md
# The install line, {:dwarpal, "~> X.Y"}, follows a new minor or major.
SERIES="${version%.*}" \
  perl -pi -e 's/(\{:dwarpal, "~> )\d+\.\d+(")/$1$ENV{SERIES}$2/g' README.md guides/getting-started.md

if [[ "${version%%.*}" != "$major" ]] && ! grep -q "to ${version%.*}" guides/upgrading.md; then
  echo "Note: guides/upgrading.md has no section for upgrading to ${version%.*}."
  confirm "Release without it?" || die "stopped"
fi

## Check

if [[ "${SKIP_CHECKS:-}" != "1" ]]; then
  run_mix format --check-formatted
  MIX_ENV=test run_mix compile --force --warnings-as-errors
  run_mix test
fi
run_mix hex.build
rm -f "dwarpal-$version.tar"

echo
git --no-pager diff --stat
confirm "Commit $version, merge into main, push, tag v$version and publish to Hex?" || die "stopped"

## Release

git commit --quiet -m "chore: release $version" -- "${files[@]}"
trap - EXIT

# From here each step is public, so say where it stopped.
step="push develop"
trap 'echo "release: failed at: $step. Finish the remaining steps by hand." >&2' ERR

git push origin develop

step="merge develop into main"
git checkout --quiet main
git merge --quiet --ff-only origin/main
git merge --no-ff develop -m "Merge develop into main"

step="push main"
git push origin main

step="tag v$version"
git tag -a "v$version" -m "v$version"
git push origin "v$version"

step="publish to Hex (from main, run: mix hex.publish)"
run_mix hex.publish

trap - ERR
git checkout --quiet develop
echo "Tagged v$version and ran mix hex.publish. If you declined there, run it again from main."
