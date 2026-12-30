#!/usr/bin/env bash
# Checks the version in pubspec.yaml and decides whether this build publishes it.
# Every branch is checked, so that mistakes show in the pull request, but only main
# publishes. Prints "version" and "publish" for $GITHUB_OUTPUT.
set -euo pipefail

fail() { echo "::error::$1" >&2; exit 1; }

full=$(sed -n 's/^version: *//p' host_app/pubspec.yaml)
[[ $full =~ ^([0-9]+)\.([0-9]{1,2})\.([0-9]{1,2})\+([0-9]+)$ ]] || fail "pubspec.yaml: \"$full\" must look like 1.2.3+10203"
version=${full%+*}
want=$((10#${BASH_REMATCH[1]} * 10000 + 10#${BASH_REMATCH[2]} * 100 + 10#${BASH_REMATCH[3]}))
[ "${BASH_REMATCH[4]}" = "$want" ] || fail "pubspec.yaml: version $version needs build number $want, not ${BASH_REMATCH[4]}"

publish=false
released=$(gh api "repos/$GITHUB_REPOSITORY/releases?per_page=100" --jq '.[] | select(.draft or .prerelease | not) | .tag_name')
if ! grep -qxF "v$version" <<< "$released"; then
  newest=$(printf '%s\n' "$released" "v$version" | sort -V | tail -1)
  [ "$newest" = "v$version" ] || fail "Version $version is older than $newest, which is already released"
  [ -s "docs/releases/$version.md" ] || fail "docs/releases/$version.md is missing"
  changelog=fastlane/metadata/android/en-US/changelogs/$want.txt
  [ -s "$changelog" ] || fail "$changelog is missing"
  [ "$(wc -m < "$changelog")" -le 500 ] || fail "$changelog is longer than the 500 characters app stores show"
  if [ "$GITHUB_REF" = refs/heads/main ] && [ "${IS_FORK:-false}" != true ]; then
    [ "${HAS_SIGNING_KEY:-}" = true ] || fail "The signing key secrets are missing. See 'Signing key' in the README"
    publish=true
  fi
fi
echo "version=$version"
echo "publish=$publish"
