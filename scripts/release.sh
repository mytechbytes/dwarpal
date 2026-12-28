#!/usr/bin/env bash
# Releases from develop by asking three things, one after the other:
#
#   1. Merge develop into main?
#   2. Create a tag?  It offers the next version, which you can change.
#   3. Push to Hex?
#
#   scripts/release.sh            # offers the next patch version
#   scripts/release.sh minor      # offers that instead: major, patch or 4.0.0
#
# SKIP_CHECKS=1 leaves out the format, compile and test run before tagging.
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

step="start"
trap 'echo "release: failed at: $step. Finish the remaining steps by hand." >&2' ERR

# main carries its own merge commits, so it can never fast-forward to develop:
# always --no-ff.
merge_into_main() {
  step="push develop"
  git push origin develop

  step="switch to main"
  git checkout --quiet main

  step="bring main up to date with origin/main"
  if git merge-base --is-ancestor main origin/main; then
    git merge --quiet --ff-only origin/main
  elif ! git merge-base --is-ancestor origin/main main; then
    echo "main and origin/main have diverged:"
    git --no-pager log --oneline --left-right main...origin/main
    if ! confirm "Join them with a merge commit?"; then
      git checkout --quiet develop
      die "main was not merged"
    fi
    git merge --no-ff --no-edit origin/main
  fi

  step="merge develop into main"
  git merge --no-ff develop -m "Merge develop into main"

  step="push main"
  git push origin main
}

## Is it safe to start?

[[ "$(git branch --show-current)" == "develop" ]] || die "switch to develop first"
[[ -z "$(git status --porcelain)" ]] || die "commit or stash your changes first"

git fetch --quiet --tags origin
git merge-base --is-ancestor origin/develop develop || die "develop is behind origin/develop; pull first"

current=$(sed -n 's/^  @version "\(.*\)"$/\1/p' mix.exs)
[[ "$current" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || die "cannot read @version from mix.exs"
major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[3]}

## The first two questions. Nothing changes until both are answered, so a new
## version is in develop before the one merge.

echo "New on develop, not yet in main:"
git --no-pager log --oneline --no-merges origin/main..develop
merge=no
if confirm "1. Merge develop into main?"; then merge=yes; fi

tag=no
if confirm "2. Create a tag?"; then
  tag=yes
  # A version that is set and written up but never tagged: a release that
  # stopped part way. Tag it as it is.
  resume=no
  if ! git rev-parse -q --verify "refs/tags/v$current" >/dev/null &&
    grep -q "^## ${current//./\\.} (" CHANGELOG.md && ! grep -q '^## Unreleased$' CHANGELOG.md; then
    resume=yes
    version=$current
    echo "   $current is already set in mix.exs and has no tag yet."
    confirm "   Tag it as v$current?" || die "nothing to tag: CHANGELOG.md has no '## Unreleased' section"
  else
    grep -q '^## Unreleased$' CHANGELOG.md || die "CHANGELOG.md has no '## Unreleased' section"

    next_major="$((major + 1)).0.0"
    next_minor="$major.$((minor + 1)).0"
    next_patch="$major.$minor.$((patch + 1))"

    resolve() {
      case "$1" in
        patch) echo "$next_patch" ;;
        minor) echo "$next_minor" ;;
        major) echo "$next_major" ;;
        *) echo "${1#v}" ;;
      esac
    }

    offered=$(resolve "${1:-patch}")
    echo "   Current version: $current (patch $next_patch, minor $next_minor, major $next_major)"
    read -r -p "   New version [$offered]: " choice
    version=$(resolve "${choice:-$offered}")

    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "'$version' is not a version like 1.2.3"
    [[ "$version" != "$current" &&
      "$(printf '%s\n%s\n' "$current" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" == "$version" ]] ||
      die "$version is not newer than $current"
    if git rev-parse -q --verify "refs/tags/v$version" >/dev/null; then die "tag v$version already exists"; fi
    if [[ "${version%%.*}" != "$major" ]] && ! grep -q "to ${version%.*}" guides/upgrading.md; then
      echo "   Note: guides/upgrading.md has no section for upgrading to ${version%.*}."
    fi

    ## Set the version

    files=(mix.exs CHANGELOG.md README.md guides/getting-started.md)
    restore() {
      git checkout --quiet -- "${files[@]}"
      echo "Nothing was released; the version edits were undone." >&2
    }
    trap restore EXIT

    step="set the version"
    VERSION="$version" perl -pi -e 's/^  \@version ".*"$/  \@version "$ENV{VERSION}"/' mix.exs
    VERSION="$version" DATE="$(date +%F)" \
      perl -pi -e 's/^## Unreleased$/## $ENV{VERSION} ($ENV{DATE})/' CHANGELOG.md
    # The install line, {:dwarpal, "~> X.Y"}, follows a new minor or major.
    SERIES="${version%.*}" \
      perl -pi -e 's/(\{:dwarpal, "~> )\d+\.\d+(")/$1$ENV{SERIES}$2/g' README.md guides/getting-started.md
  fi

  if [[ "${SKIP_CHECKS:-}" != "1" ]]; then
    step="checks"
    run_mix format --check-formatted
    MIX_ENV=test run_mix compile --force --warnings-as-errors
    # No keyboard: the installer tests would otherwise stop to ask their questions.
    run_mix test </dev/null
  fi

  if [[ $resume == no ]]; then
    step="commit the version"
    git commit --quiet -m "chore: release $version" -- "${files[@]}"
    trap - EXIT
  fi
fi

if [[ $merge == yes ]]; then merge_into_main; fi

if [[ $tag == yes ]]; then
  step="push develop"
  git push origin develop

  step="tag v$version"
  git tag -a "v$version" -m "v$version"
  git push origin "v$version"
fi

## The third question

branch=$(git branch --show-current)
if [[ $tag == no ]]; then
  echo "No new version: mix.exs still says $current, which Hex will refuse if it is already published."
fi
if confirm "3. Push to Hex (from $branch)?"; then
  step="publish to Hex (on $branch, run: mix hex.publish)"
  if ! run_mix hex.user whoami >/dev/null 2>&1; then
    echo "Not signed in to Hex. On $branch, run: mix hex.user auth && mix hex.publish" >&2
    exit 1
  fi
  run_mix hex.publish
fi

git checkout --quiet develop
echo "Done."
