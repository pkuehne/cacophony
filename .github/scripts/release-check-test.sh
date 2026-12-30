#!/usr/bin/env bash
# Tests release-check.sh against a stand-in for GitHub's list of releases.
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/release-check.sh
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/host_app" "$dir/docs/releases"
printf '#!/bin/sh\n[ -z "$RELEASED" ] && exit 1\nprintf "%%s\\n" $RELEASED\n' > "$dir/bin/gh"
chmod +x "$dir/bin/gh"
store=$dir/fastlane/metadata/android/en-US/changelogs
mkdir -p "$store"
echo notes | tee "$dir/docs/releases/"{1.2.0,1.4.0,1.5.0,1.10.0}.md "$store/"{10200,11000}.txt > /dev/null
printf '%501s' x > "$store/10500.txt"
cd "$dir"

# expect <description> <text expected in the output> <version> [NAME=value...]
expect() {
  echo "version: $3" > host_app/pubspec.yaml
  local out
  out=$(env PATH="$dir/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_REF=refs/heads/main HAS_SIGNING_KEY=true \
    RELEASED="v1.0.0 v1.1.0" "${@:4}" "$script" 2>&1) || true
  case $out in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: $out"; exit 1 ;; esac
}
expect 'main publishes a new version'        publish=true      1.2.0+10200
expect 'an ordinary merge does not publish'  publish=false     1.1.0+10100
expect 'a branch never publishes'            publish=false     1.2.0+10200 GITHUB_REF=refs/heads/x
expect 'a fork never publishes'              publish=false     1.2.0+10200 IS_FORK=true HAS_SIGNING_KEY=false
expect '1.10 is newer than 1.9'              publish=true      1.10.0+11000 RELEASED=v1.9.0
expect 'an older version is refused'         'older than v1.1.0' 1.0.5+10005
expect 'a wrong build number is refused'     'needs build number 10200' 1.2.0+3
expect 'a missing build number is refused'   'must look like'  1.2.0
expect 'missing notes are refused, on any branch' '1.3.0.md is missing' 1.3.0+10300 GITHUB_REF=refs/heads/x
expect 'a missing store changelog is refused' '10400.txt is missing' 1.4.0+10400
expect 'a long store changelog is refused'   'longer than the 500' 1.5.0+10500
expect 'a missing signing key is refused'    'signing key secrets' 1.2.0+10200 HAS_SIGNING_KEY=false
RESULT=$(env PATH="$dir/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_REF=refs/heads/main RELEASED= "$script" 2>&1) \
  && { echo "FAIL published without reaching GitHub: $RESULT"; exit 1; }
echo 'ok   nothing is published when GitHub cannot be reached'
